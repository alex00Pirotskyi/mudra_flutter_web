import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'ble_transport.dart';
import 'discovery.dart';
import 'package:url_launcher/url_launcher.dart';

const bridgeRevision=String.fromEnvironment('BRIDGE_REVISION',defaultValue:'local');
String get buildLabel=>bridgeRevision.length==40?bridgeRevision.substring(0,12):'local';
void main() => runApp(const MaterialApp(title:'Mudra Bridge',debugShowCheckedModeBanner: false, home: Gateway()));
String hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2,'0')).join();
Uint8List unhex(String s) => Uint8List.fromList([for(int i=0;i<s.length;i+=2) int.parse(s.substring(i,i+2),radix:16)]);

class Gateway extends StatefulWidget {
  const Gateway({super.key});
  @override State<Gateway> createState()=>_GatewayState();
}
class _GatewayState extends State<Gateway> {
  static const relayOrigin=String.fromEnvironment('RELAY_URL',defaultValue:'https://mudra-web.alex-pirotskiy.workers.dev');
  final token=TextEditingController();
  final storage=const FlutterSecureStorage(mOptions:MacOsOptions(accountName:'MudraBridge',useDataProtectionKeyChain:false));
  final discovery=MudraDiscovery();
  final approved=<String,MudraDevice>{};
  final writable=<String>{};
  late final BridgeBle ble;
  final frames=<Map<String,dynamic>>[];
  WebSocket? socket;
  Timer? retry, batch, discoveryTimer;
  Future<void>? scanTask;
  Completer<void>? cancelScan;
  String? discoveryError,connectingId,controller;
  bool remoteDiscovery=false,permissionBusy=false;
  int controlGeneration=0;
  bool active=false, dialing=false, busy=false, scanning=false, paired=false, linking=false;
  String? pairingCode, linkedEmail;
  int linkGeneration=0;
  int seq=0, dropped=0, notificationSeq=0, pending=0, generation=0;
  int? outstanding;
  String status='Not linked';
  Future<void> tail=Future.value();

  @override void initState(){
    super.initState();
    ble=BridgeBle(onFound:(d){
      if(!mounted||!scanning)return;
      setState(()=>discovery.add(d));
    },onDisconnected:(id){
      if(!mounted)return;
      approved.remove(id);writable.remove(id);state();
      if(active)unawaited(scan());
    },onValue:(id,service,ch,data,timestamp){
      if(!active||socket==null||!approved.containsKey(id))return;
      if(data.length>512||frames.length>=2048){dropped++;return;}
      frames.add({'device':id,'service':service,'characteristic':ch,'hex':hex(data),'timestamp':timestamp,'receivedUs':DateTime.now().microsecondsSinceEpoch,'sequence':++notificationSeq});
    });
    ble.initialize();
    discoveryTimer=Timer.periodic(const Duration(seconds:5),(_){
      if(active&&approved.isEmpty&&!busy)unawaited(scan());
    });
    batch=Timer.periodic(const Duration(milliseconds:20),(_)=>flush());
    unawaited(load());
  }
  Future<void> load() async {
    try{
      final e=await storage.read(key:'relay'),t=await storage.read(key:'token'),email=await storage.read(key:'email');
      final remote=await storage.read(key:'remoteDiscovery');
      if(!mounted)return;
      if(e==relayOrigin&&t!=null&&RegExp(r'^[a-f0-9]{64}\.[a-zA-Z0-9_-]+\.[a-f0-9]{64}$').hasMatch(t)){
        setState((){token.text=t;paired=true;linkedEmail=email;remoteDiscovery=remote=='true';});
        await start();
      }
    }catch(_){if(mounted)setState(()=>status='Secure storage unavailable');}
  }
  Future<Map<String,dynamic>> postPair(String action,Map<String,dynamic> data) async {
    final client=HttpClient()..connectionTimeout=const Duration(seconds:10);
    try{
      final req=await client.postUrl(Uri.parse(relayOrigin).resolve('/auth/pair/$action')).timeout(const Duration(seconds:12));
      req.headers.contentType=ContentType.json;
      req.write(jsonEncode(data));
      final res=await req.close().timeout(const Duration(seconds:15));
      final raw=await res.transform(utf8.decoder).join().timeout(const Duration(seconds:15));
      final m=jsonDecode(raw) as Map<String,dynamic>;
      if(res.statusCode!=200)throw StateError(m['error']?.toString()??'Pairing unavailable');
      return m;
    }finally{client.close(force:true);}
  }
  Future<void> linkAccount() async {
    if(linking||active)return;
    final epoch=++linkGeneration;
    setState((){linking=true;status='Opening account sign-in';});
    try{
      final m=await postPair('start',{'name':Platform.localHostname});
      if(!mounted||epoch!=linkGeneration)return;
      final id=m['id'] as String,secret=m['secret'] as String;
      final url=Uri.parse(relayOrigin).replace(queryParameters:{'pair':id});
      setState((){pairingCode=m['code'] as String;status='Confirm this computer in your browser';});
      if(!await launchUrl(url,mode:LaunchMode.externalApplication))throw StateError('Could not open browser');
      final deadline=DateTime.now().add(const Duration(minutes:5));
      while(mounted&&epoch==linkGeneration&&DateTime.now().isBefore(deadline)){
        await Future<void>.delayed(const Duration(seconds:2));
        if(!mounted||epoch!=linkGeneration)return;
        final result=await postPair('poll',{'id':id,'secret':secret});
        if(!mounted||epoch!=linkGeneration)return;
        if(result['status']!='approved')continue;
        final credential=result['token'] as String;
        await storage.write(key:'relay',value:relayOrigin);
        await storage.write(key:'token',value:credential);
        await storage.write(key:'email',value:result['login'] as String);
        await storage.delete(key:'remoteDiscovery');
        if(!mounted||epoch!=linkGeneration)return;
        setState((){token.text=credential;paired=true;linkedEmail=result['login'];remoteDiscovery=false;pairingCode=null;});
        await start();
        return;
      }
      if(mounted&&epoch==linkGeneration)setState(()=>status='Link expired. Try again.');
    }catch(e){if(mounted&&epoch==linkGeneration)setState(()=>status='Link failed. Try again.');}
    finally{if(mounted&&epoch==linkGeneration)setState((){linking=false;pairingCode=null;});}
  }
  void cancelLink(){linkGeneration++;setState((){linking=false;pairingCode=null;status='Not linked';});}
  Future<void> openWeb() async {await launchUrl(Uri.parse(relayOrigin),mode:LaunchMode.externalApplication);}
  void send(Map<String,dynamic> message){try{socket?.add(jsonEncode(message));}catch(_){}}
  void state(){
    send({'type':'state','revision':bridgeRevision,'remoteDiscovery':remoteDiscovery,
      'available':remoteDiscovery?[for(final d in discovery.devices.where((d)=>!approved.containsKey(d.id)&&d.id.length<=150).take(64))
        {'id':d.id,'name':d.name.substring(0,d.name.length.clamp(0,150).toInt()),'system':d.system,'rssi':d.rssi==null?null:d.rssi!.clamp(-127,20).toInt()}]:[],
      'scanning':scanning,'connecting':connectingId,'discoveryError':discoveryError==null?null:discoveryError!.substring(0,discoveryError!.length.clamp(0,300).toInt()),
      'devices':[for(final d in approved.values){'id':d.id,'name':d.name.substring(0,d.name.length.clamp(0,150).toInt()),'writable':writable.contains(d.id)}]});
    if(mounted)setState((){});
  }
  Future<void> setRemoteDiscovery(bool enabled)async{
    if(!mounted||!paired||permissionBusy)return;
    final epoch=linkGeneration;
    setState(()=>permissionBusy=true);
    try{
      if(!enabled){remoteDiscovery=false;state();await stopDiscovery();}
      await storage.write(key:'remoteDiscovery',value:enabled?'true':'false');
      if(!mounted||epoch!=linkGeneration)return;
      remoteDiscovery=enabled;state();
      if(enabled&&active&&approved.isEmpty)unawaited(scan());
    }catch(_){if(mounted)setState(()=>discoveryError='Could not save permission.');}
    finally{if(mounted)setState(()=>permissionBusy=false);}
  }
  bool ownsRequest(Map<String,dynamic> m,int epoch,int lease)=>mounted&&active&&socket!=null&&epoch==generation&&lease==controlGeneration&&controller!=null&&m['requester']==controller;

  void flush(){
    if(socket==null||outstanding!=null||frames.isEmpty)return;
    final count=frames.length.clamp(0,64).toInt(),chunk=frames.sublist(0,count);
    frames.removeRange(0,count);outstanding=++seq;
    send({'type':'batch','seq':seq,'dropped':dropped,'frames':chunk});
  }
  Uri relayUri(){
    final u=Uri.parse(relayOrigin);
    if(u.scheme!='https'||u.host.isEmpty||u.userInfo.isNotEmpty||u.hasQuery||u.hasFragment)throw FormatException('Use the HTTPS origin of your relay');
    return u.replace(scheme:'wss',path:'/ws/bridge');
  }
  Future<void> start() async {
    if(active||!paired||!mounted)return;
    setState((){active=true;status='Connecting';});
    await dial();
  }
  Future<void> dial() async {
    if(!active||dialing||socket!=null)return;dialing=true;final epoch=generation;
    try{
      final s=await WebSocket.connect(relayUri().toString(),headers:{'Authorization':'Bearer ${token.text.trim()}'}).timeout(const Duration(seconds:10));
      if(!active||epoch!=generation){await s.close();return;}
      socket=s;controller=null;controlGeneration++;s.pingInterval=const Duration(seconds:20);outstanding=null;frames.clear();
      setState(()=>status='Authenticating');
      s.listen((raw){if(socket==s)handle(raw);},onDone:()=>lost(s),onError:(_)=>lost(s),cancelOnError:true);
    }catch(_){if(active&&mounted){setState(()=>status='Relay unavailable; retrying');schedule();}}
    finally{dialing=false;}
  }
  void schedule(){retry?.cancel();if(active)retry=Timer(const Duration(seconds:4),()=>unawaited(dial()));}
  void lost(WebSocket s){if(socket!=s)return;socket=null;controller=null;controlGeneration++;generation++;pending=0;dropped+=frames.length;frames.clear();outstanding=null;
    if(mounted)setState(()=>status='Relay disconnected');schedule();}
  Future<void> stop() async {active=false;controller=null;controlGeneration++;generation++;retry?.cancel();await stopDiscovery();final s=socket;socket=null;await s?.close();frames.clear();outstanding=null;pending=0;
    if(mounted)setState(()=>status='Remote access disabled');}
  Future<void> forget() async {linkGeneration++;remoteDiscovery=false;await stop();await tail;final ids=approved.keys.toList();approved.clear();writable.clear();for(final id in ids){try{await ble.disconnect(id);}catch(_){}}await storage.delete(key:'token');await storage.delete(key:'email');await storage.delete(key:'remoteDiscovery');if(mounted)setState((){token.clear();paired=false;remoteDiscovery=false;linkedEmail=null;linking=false;pairingCode=null;status='Not linked';});}
  void handle(dynamic raw){
    if(raw is! String||raw.length>16384)return;
    dynamic m;try{m=jsonDecode(raw);}catch(_){return;}if(m is! Map<String,dynamic>)return;
    if(m['type']=='hello'){if(m['version']!=1){unawaited(stop());return;}setState(()=>status='Online');state();if(approved.isEmpty)unawaited(scan());return;}
    if(m['type']=='controller'){
      final owner=m['requester'];controller=owner is String&&owner.isNotEmpty?owner:null;
      controlGeneration++;dropped+=frames.length;frames.clear();return;
    }
    if(m['type']=='ack'&&m['seq']==outstanding){outstanding=null;return;}
    if(m['type']!='command'||controller==null||m['requester']!=controller)return;
    if(pending>=32){result(m,error:'Gateway queue full');return;}
    final epoch=generation,lease=controlGeneration;pending++;
    tail=tail.then((_) async {try{if(ownsRequest(m,epoch,lease))await execute(m,epoch,lease);}finally{if(epoch==generation)pending--;}});
  }
  void result(Map<String,dynamic> m,{Object? data,String? error})=>send({'type':'result','id':m['id'],'requester':m['requester'],'ok':error==null,'data':data,'error':error});
  Future<void> execute(Map<String,dynamic> m,int epoch,int lease) async {
    try{
      final op=m['op'] as String;
      if(op=='scan'||op=='connect'||op=='disconnect'){
        if(!remoteDiscovery)throw StateError('Enable web device connection on Mudra Bridge');
        bool allowed()=>ownsRequest(m,epoch,lease)&&remoteDiscovery;
        if(op=='scan'){
          if(scanTask!=null){await scanTask;}else{await scan(remote:true);}
          if(allowed())result(m,data:discoveryError==null?null:{'warning':discoveryError});
          return;
        }
        final id=m['device'] as String;
        if(op=='connect'){
          final candidates=discovery.devices.where((d)=>d.id==id).toList();
          if(candidates.isEmpty||!isMudraName(candidates.first.name))throw StateError('Device is no longer in the nearby Mudra list; scan again.');
          if(!approved.containsKey(id))await connectNow(candidates.first,allowed);
        }else{
          if(!approved.containsKey(id))throw StateError('Device is not connected');
          await disconnectNow(id);
        }
        if(allowed())result(m);
        return;
      }
      final id=m['device'] as String;
      await stopDiscovery();
      if(!ownsRequest(m,epoch,lease))return;
      if(!approved.containsKey(id))throw StateError('Device not locally approved');
      if(op=='write'&&!writable.contains(id))throw StateError('Writes not locally approved');
      if(op=='discover'){
        final services=await ble.discover(id);
        if(ownsRequest(m,epoch,lease))result(m,data:services);return;
      }
      final service=m['service'] as String,ch=m['characteristic'] as String;
      Object? data;
      switch(op){
        case 'read':data=hex(await ble.read(id,service,ch));break;
        case 'write':
          final bytes=unhex(m['hex'] as String);if(bytes.isEmpty||bytes.length>512)throw FormatException('Invalid write');
          await ble.write(id,service,ch,bytes,withoutResponse:m['withResponse']!=true);break;
        case 'subscribe':
          await ble.subscribe(id,service,ch);break;
        case 'unsubscribe':await ble.unsubscribe(id,service,ch);break;
        default:throw StateError('Unsupported command');
      }
      if(ownsRequest(m,epoch,lease))result(m,data:data);
    }catch(e){if(ownsRequest(m,epoch,lease))result(m,error:e.toString().substring(0,e.toString().length.clamp(0,300).toInt()));}
  }
  Future<void> scan({bool remote=false}) async {
    if(!mounted||!active||scanTask!=null||busy||(!remote&&pending>0))return;
    final cancellation=Completer<void>();
    cancelScan=cancellation;
    setState((){scanning=true;discoveryError=null;discovery.begin();});
    scanTask=runScan(cancellation);state();
    try{await scanTask;}finally{scanTask=null;cancelScan=null;if(mounted){scanning=false;state();}}
  }
  Future<void> runScan(Completer<void> cancellation) async {
    bool complete=false;
    try{
      await ble.checkAvailability();
      if(cancellation.isCompleted||!mounted)return;
      // System devices often no longer advertise, particularly in Windows HID mode.
      try{await ble.systemDevices();}catch(_){
        if(mounted)setState(()=>discoveryError='System device lookup failed; scanning nearby devices.');
      }
      if(cancellation.isCompleted||!mounted)return;
      await ble.startScan();
      await Future.any([cancellation.future,Future<void>.delayed(Duration(milliseconds:Platform.isWindows?1400:2000))]);
      complete=!cancellation.isCompleted;
    }catch(e){if(mounted&&!cancellation.isCompleted)setState(()=>discoveryError=e.toString().replaceFirst('Bad state: ',''));}
    finally{
      try{await ble.stopScan();}catch(_){}
      if(complete&&mounted)setState(()=>discovery.finish(connected:approved.keys.toSet()));
    }
  }
  Future<void> stopDiscovery() async {
    final c=cancelScan;
    if(c!=null&&!c.isCompleted)c.complete();
    await scanTask;
  }
  Future<void> connectNow(MudraDevice d,bool Function() allowed) async{
    if(!allowed()||busy||approved.length>=8||!isMudraName(d.name))throw StateError('Connection unavailable');
    if(approved.containsKey(d.id))return;
    busy=true;connectingId=d.id;discoveryError=null;state();
    bool started=false;
    try{
      await stopDiscovery();
      if(!allowed())throw StateError('Connection cancelled');
      started=true;
      await ble.connect(d.id);
      if(!allowed())throw StateError('Connection cancelled');
      approved[d.id]=d;writable.add(d.id);
    }catch(e){
      if(started){try{await ble.disconnect(d.id);}catch(_){}}
      if(mounted)discoveryError='Connection failed: $e';
      rethrow;
    }finally{if(mounted){busy=false;connectingId=null;state();}}
  }
  Future<void> connect(MudraDevice d) async {
    if(!active||busy||pending>0)return;
    final epoch=generation;
    tail=tail.then((_)async{
      try{await connectNow(d,()=>mounted&&active&&epoch==generation);}
      catch(e){if(mounted){discoveryError=e.toString();state();}}
    });
    await tail;
  }
  Future<void> disconnectNow(String id) async {
    approved.remove(id);writable.remove(id);state();
    await ble.disconnect(id);
  }
  Future<void> disconnect(String id) async {
    approved.remove(id);writable.remove(id);state();
    tail=tail.then((_)async{try{await ble.disconnect(id);}catch(e){if(mounted){discoveryError=e.toString();state();}}});
    await tail;
    if(active&&mounted)unawaited(scan());
  }
  @override void dispose(){
    active=false;linkGeneration++;generation++;discoveryTimer?.cancel();retry?.cancel();batch?.cancel();socket?.close();
    unawaited(stopDiscovery().whenComplete(()=>ble.dispose()));
    token.dispose();super.dispose();
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text('Mudra Bridge · $buildLabel')),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560),child:ListView(padding:const EdgeInsets.all(24),children:[
    Text(status,style:Theme.of(context).textTheme.headlineSmall),
    Text('Build $buildLabel',style:Theme.of(context).textTheme.bodySmall),
    if(linkedEmail!=null)Text(linkedEmail!),
    if(!paired)...[
      const Text('Sign in once to link this computer to your Mudra account.'),
      if(pairingCode!=null)SelectableText('Confirm code: $pairingCode',style:Theme.of(context).textTheme.headlineSmall),
      FilledButton(onPressed:linking?null:()=>unawaited(linkAccount()),child:Text(linking?'Waiting for browser…':'Sign in with browser')),
      if(linking)TextButton(onPressed:cancelLink,child:const Text('Cancel')),
    ]else...[
      FilledButton(onPressed:()=>unawaited(openWeb()),child:const Text('Open Mudra Web')),
      SwitchListTile(title:const Text('Connect devices from Mudra Web'),subtitle:const Text('Allow your linked account to discover, connect, disconnect and control nearby Mudra bands. Enable once on this computer.'),value:remoteDiscovery,onChanged:permissionBusy?null:(v)=>unawaited(setRemoteDiscovery(v))),
      Wrap(spacing:8,children:[if(!active)OutlinedButton(onPressed:()=>unawaited(start()),child:const Text('Start bridge')),if(active)OutlinedButton(onPressed:()=>unawaited(stop()),child:const Text('Stop bridge')),TextButton(onPressed:permissionBusy?null:()=>unawaited(forget()),child:const Text('Unlink computer'))]),
    ],
    const Divider(),
    if(paired)...[
      Text('${approved.length} Mudra device(s) connected',style:Theme.of(context).textTheme.titleMedium),
      if(remoteDiscovery)const Text('Manage devices and run tests in Mudra Web.'),
      ExpansionTile(title:const Text('Local Bluetooth diagnostics'),children:[
      for(final d in approved.values)Card(child:Column(children:[
        ListTile(leading:const Icon(Icons.bluetooth_connected),title:Text(d.name),subtitle:const Text('Connected · available remotely'),trailing:IconButton(tooltip:'Disconnect',icon:const Icon(Icons.close),onPressed:()=>unawaited(disconnect(d.id)))),
        SwitchListTile(title:const Text('Allow remote GATT writes'),value:writable.contains(d.id),onChanged:(v){if(v){writable.add(d.id);}else{writable.remove(d.id);}state();}),
      ])),
      const SizedBox(height:16),
      Row(children:[Expanded(child:Text('Available Mudra devices',style:Theme.of(context).textTheme.titleMedium)),IconButton(tooltip:'Refresh devices',onPressed:!active||scanning||busy?null:()=>unawaited(scan()),icon:const Icon(Icons.refresh))]),
      if(scanning)const LinearProgressIndicator(),
      if(discoveryError!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(discoveryError!)),
      if(active&&discovery.devices.where((d)=>!approved.containsKey(d.id)).isEmpty&&!scanning)
        const Padding(padding:EdgeInsets.all(12),child:Text('No nearby Mudra devices found. Make sure the band is powered on.')),
      for(final d in discovery.devices.where((d)=>!approved.containsKey(d.id)))Card(child:ListTile(
        leading:const Icon(Icons.bluetooth),title:Text(d.name),
        subtitle:Text([if(d.system)'System device',if(d.rssi!=null)'${d.rssi} dBm',d.id].join(' · ')),
        trailing:connectingId==d.id?const SizedBox(width:22,height:22,child:CircularProgressIndicator(strokeWidth:2)):
          FilledButton(onPressed:!active||busy?null:()=>unawaited(connect(d)),child:const Text('Connect')),
      )),
      const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Connecting a band makes it available to your signed-in remote account, including GATT writes. You can disable writes or disconnect anytime.')),
      ]),
    ],
    const Divider(),Text('Dropped live notifications: $dropped · queued: ${frames.length}'),
  ]))));
}

