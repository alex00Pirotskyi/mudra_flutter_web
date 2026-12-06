import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:permission_handler/permission_handler.dart';

void main() => runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: Gateway()));
String hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2,'0')).join();
Uint8List unhex(String s) => Uint8List.fromList([for(int i=0;i<s.length;i+=2) int.parse(s.substring(i,i+2),radix:16)]);
String norm(String u) => u.toLowerCase().replaceFirst(RegExp(r'^0000([0-9a-f]{4})-0000-1000-8000-00805f9b34fb$'),r'$1');

class Gateway extends StatefulWidget {
  const Gateway({super.key});
  @override State<Gateway> createState()=>_GatewayState();
}
class _GatewayState extends State<Gateway> {
  final endpoint=TextEditingController(text: const String.fromEnvironment('RELAY_URL'));
  final token=TextEditingController();
  final storage=const FlutterSecureStorage();
  final devices=<String,BleDevice>{};
  final approved=<String,BleDevice>{};
  final writable=<String>{};
  final routes=<String,String>{};
  final frames=<Map<String,dynamic>>[];
  WebSocket? socket;
  Timer? retry, batch;
  bool active=false, dialing=false, busy=false, scanning=false, paired=false;
  int seq=0, dropped=0, notificationSeq=0, pending=0, generation=0;
  int? outstanding;
  String status='Not linked';
  Future<void> tail=Future.value();

  @override void initState(){
    super.initState();
    UniversalBle.onScanResult=(BleDevice d){if(!mounted)return;setState(()=>devices[d.deviceId]=d);};
    UniversalBle.onConnectionChange=(id,connected,error){
      if(!mounted||connected)return;
      approved.remove(id);writable.remove(id);routes.removeWhere((k,v)=>k.startsWith('$id|'));state();
    };
    UniversalBle.onValueChange=(String id,String ch,Uint8List data,int? timestamp){
      final service=routes['$id|${norm(ch)}'];
      if(!active||socket==null||!approved.containsKey(id)||service==null)return;
      if(data.length>512||frames.length>=2048){dropped++;return;}
      frames.add({'device':id,'service':service,'characteristic':ch,'hex':hex(data),'timestamp':timestamp,'receivedUs':DateTime.now().microsecondsSinceEpoch,'sequence':++notificationSeq});
    };
    batch=Timer.periodic(const Duration(milliseconds:20),(_)=>flush());
    unawaited(load());
  }
  Future<void> load() async {
    try{final e=await storage.read(key:'relay');final t=await storage.read(key:'token');
      if(mounted)setState((){if(e!=null)endpoint.text=e;if(t!=null){token.text=t;paired=true;}});
    }catch(_){if(mounted)setState(()=>status='Secure storage unavailable; credentials not saved');}
  }
  void send(Map<String,dynamic> message){try{socket?.add(jsonEncode(message));}catch(_){}}
  void state(){send({'type':'state','devices':[for(final d in approved.values){'id':d.deviceId,'name':(d.name??'BLE device').substring(0,(d.name??'BLE device').length.clamp(0,150).toInt()),'writable':writable.contains(d.deviceId)}]});if(mounted)setState((){});}
  void flush(){
    if(socket==null||outstanding!=null||frames.isEmpty)return;
    final count=frames.length.clamp(0,64).toInt(),chunk=frames.sublist(0,count);
    frames.removeRange(0,count);outstanding=++seq;
    send({'type':'batch','seq':seq,'dropped':dropped,'frames':chunk});
  }
  Uri relayUri(){
    final u=Uri.parse(endpoint.text.trim());
    if(u.scheme!='https'||u.host.isEmpty||u.userInfo.isNotEmpty||u.hasQuery||u.hasFragment)throw FormatException('Use the HTTPS origin of your relay');
    return u.replace(scheme:'wss',path:'/ws/bridge');
  }
  Future<void> start() async {
    if(active)return;
    try{relayUri();if(!RegExp(r'^[a-f0-9]{64}\.[a-zA-Z0-9_-]+\.[a-f0-9]{64}).hasMatch(token.text.trim()))throw FormatException('Invalid gateway credential');
      await storage.write(key:'relay',value:endpoint.text.trim());await storage.write(key:'token',value:token.text.trim());
      setState((){active=true;paired=true;status='Connecting';});await dial();
    }catch(e){if(mounted)setState(()=>status='Cannot start: ${e.runtimeType}');}
  }
  Future<void> dial() async {
    if(!active||dialing||socket!=null)return;dialing=true;final epoch=generation;
    try{
      final s=await WebSocket.connect(relayUri().toString(),headers:{'Authorization':'Bearer ${token.text.trim()}'}).timeout(const Duration(seconds:10));
      if(!active||epoch!=generation){await s.close();return;}
      socket=s;s.pingInterval=const Duration(seconds:20);outstanding=null;frames.clear();
      setState(()=>status='Authenticating');
      s.listen((raw){if(socket==s)handle(raw);},onDone:()=>lost(s),onError:(_)=>lost(s),cancelOnError:true);
    }catch(_){if(active&&mounted){setState(()=>status='Relay unavailable; retrying');schedule();}}
    finally{dialing=false;}
  }
  void schedule(){retry?.cancel();if(active)retry=Timer(const Duration(seconds:4),()=>unawaited(dial()));}
  void lost(WebSocket s){if(socket!=s)return;socket=null;generation++;pending=0;dropped+=frames.length;frames.clear();outstanding=null;
    if(mounted)setState(()=>status='Relay disconnected');schedule();}
  Future<void> stop() async {active=false;generation++;retry?.cancel();final s=socket;socket=null;await s?.close();frames.clear();outstanding=null;pending=0;
    if(mounted)setState(()=>status='Remote access disabled');}
  Future<void> forget() async {await stop();await storage.delete(key:'token');if(mounted)setState((){token.clear();paired=false;});}
  void handle(dynamic raw){
    if(raw is! String||raw.length>16384)return;
    dynamic m;try{m=jsonDecode(raw);}catch(_){return;}if(m is! Map<String,dynamic>)return;
    if(m['type']=='hello'){if(m['version']!=1){unawaited(stop());return;}setState(()=>status='Online');state();return;}
    if(m['type']=='ack'&&m['seq']==outstanding){outstanding=null;return;}
    if(m['type']!='command')return;
    if(pending>=32){result(m,error:'Gateway queue full');return;}
    final epoch=generation;pending++;
    tail=tail.then((_) async {if(epoch!=generation||!active)return;try{await execute(m,epoch);}finally{if(epoch==generation)pending--;}});
  }
  void result(Map<String,dynamic> m,{Object? data,String? error})=>send({'type':'result','id':m['id'],'requester':m['requester'],'ok':error==null,'data':data,'error':error});
  Future<void> execute(Map<String,dynamic> m,int epoch) async {
    try{
      final id=m['device'] as String,op=m['op'] as String;
      if(!approved.containsKey(id))throw StateError('Device not locally approved');
      if(op=='write'&&!writable.contains(id))throw StateError('Writes not locally approved');
      if(op=='discover'){
        final services=await UniversalBle.discoverServices(id);
        if(epoch==generation)result(m,data:[for(final s in services){'uuid':s.uuid,'characteristics':[for(final c in s.characteristics){'uuid':c.uuid,'properties':c.properties.map((p)=>p.name).toList()}]}]);return;
      }
      final service=m['service'] as String,ch=m['characteristic'] as String,key='$id|${norm(ch)}';
      Object? data;
      switch(op){
        case 'read':data=hex(await UniversalBle.read(id,service,ch));break;
        case 'write':
          final bytes=unhex(m['hex'] as String);if(bytes.isEmpty||bytes.length>512)throw FormatException('Invalid write');
          await UniversalBle.write(id,service,ch,bytes,withoutResponse:m['withResponse']!=true);break;
        case 'subscribe':
          if(routes.containsKey(key)&&routes[key]!=service)throw StateError('Ambiguous characteristic UUID');
          routes[key]=service;
          try{await UniversalBle.subscribeNotifications(id,service,ch);}catch(_){routes.remove(key);rethrow;}break;
        case 'unsubscribe':await UniversalBle.unsubscribe(id,service,ch);routes.remove(key);break;
        default:throw StateError('Unsupported command');
      }
      if(epoch==generation)result(m,data:data);
    }catch(e){if(epoch==generation)result(m,error:e.toString().substring(0,e.toString().length.clamp(0,300).toInt()));}
  }
  Future<void> scan() async {
    if(scanning||busy)return;setState(()=>scanning=true);
    try{
      if(Platform.isAndroid){await [Permission.bluetoothScan,Permission.bluetoothConnect,Permission.locationWhenInUse].request();}
      await UniversalBle.startScan();await Future<void>.delayed(const Duration(seconds:5));
    }catch(e){if(mounted)setState(()=>status='Scan failed: $e');}
    finally{try{await UniversalBle.stopScan();}catch(_){}if(mounted)setState(()=>scanning=false);}
  }
  Future<void> connect(BleDevice d) async {
    if(busy||approved.length>=8)return;setState(()=>busy=true);
    try{await UniversalBle.connect(d.deviceId);approved[d.deviceId]=d;state();}
    catch(e){if(mounted)setState(()=>status='BLE connect failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> disconnect(String id) async {
    approved.remove(id);writable.remove(id);state();
    // Serialize disconnect behind in-flight commands; queued commands recheck approval.
    tail=tail.then((_)async{try{await UniversalBle.disconnect(id);}catch(_){}routes.removeWhere((k,v)=>k.startsWith('$id|'));});await tail;
  }
  @override void dispose(){active=false;retry?.cancel();batch?.cancel();socket?.close();for(final id in approved.keys){unawaited(UniversalBle.disconnect(id));}endpoint.dispose();token.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Mudra Bridge')),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560),child:ListView(padding:const EdgeInsets.all(24),children:[
    Text(status,style:Theme.of(context).textTheme.headlineSmall),
    const Text('Link this computer to your web account, then connect and approve a nearby device. Keep this application running.'),
    const SizedBox(height:16),TextField(controller:endpoint,enabled:!active,decoration:const InputDecoration(labelText:'HTTPS relay origin')),
    if(!paired)TextField(controller:token,obscureText:true,enabled:!active,decoration:const InputDecoration(labelText:'Gateway credential from website')),
    Wrap(spacing:8,children:[FilledButton(onPressed:active?null:()=>unawaited(start()),child:const Text('Enable remote access')),OutlinedButton(onPressed:active?()=>unawaited(stop()):null,child:const Text('Stop')),TextButton(onPressed:()=>unawaited(forget()),child:const Text('Forget account'))]),
    const Divider(),Text('Connected devices · ${approved.length}'),
    for(final d in approved.values)Card(child:Column(children:[ListTile(title:Text(d.name??'BLE device'),subtitle:Text(d.deviceId),trailing:IconButton(icon:const Icon(Icons.close),onPressed:()=>unawaited(disconnect(d.deviceId)))),SwitchListTile(title:const Text('Allow remote GATT writes'),subtitle:const Text('Only enable for devices you are authorized to control.'),value:writable.contains(d.deviceId),onChanged:(v){if(v){writable.add(d.deviceId);}else{writable.remove(d.deviceId);}state();})])),
    OutlinedButton(onPressed:scanning||busy?null:()=>unawaited(scan()),child:Text(scanning?'Scanning…':'Scan nearby BLE devices')),
    for(final d in devices.values.where((d)=>!approved.containsKey(d.deviceId)))ListTile(title:Text(d.name??'Unnamed BLE device'),subtitle:Text(d.deviceId),trailing:TextButton(onPressed:busy?null:()=>unawaited(connect(d)),child:const Text('Connect'))),
    const Divider(),Text('Dropped live notifications: $dropped · queued: ${frames.length}'),
  ]))));
}
).hasMatch(token.text.trim()))throw FormatException('Invalid gateway credential');
      await storage.write(key:'relay',value:endpoint.text.trim());await storage.write(key:'token',value:token.text.trim());
      setState((){active=true;paired=true;status='Connecting';});await dial();
    }catch(e){if(mounted)setState(()=>status='Cannot start: ${e.runtimeType}');}
  }
  Future<void> dial() async {
    if(!active||dialing||socket!=null)return;dialing=true;final epoch=generation;
    try{
      final s=await WebSocket.connect(relayUri().toString(),headers:{'Authorization':'Bearer ${token.text.trim()}'}).timeout(const Duration(seconds:10));
      if(!active||epoch!=generation){await s.close();return;}
      socket=s;s.pingInterval=const Duration(seconds:20);outstanding=null;frames.clear();
      setState(()=>status='Authenticating');
      s.listen((raw){if(socket==s)handle(raw);},onDone:()=>lost(s),onError:(_)=>lost(s),cancelOnError:true);
    }catch(_){if(active&&mounted){setState(()=>status='Relay unavailable; retrying');schedule();}}
    finally{dialing=false;}
  }
  void schedule(){retry?.cancel();if(active)retry=Timer(const Duration(seconds:4),()=>unawaited(dial()));}
  void lost(WebSocket s){if(socket!=s)return;socket=null;generation++;pending=0;dropped+=frames.length;frames.clear();outstanding=null;
    if(mounted)setState(()=>status='Relay disconnected');schedule();}
  Future<void> stop() async {active=false;generation++;retry?.cancel();final s=socket;socket=null;await s?.close();frames.clear();outstanding=null;pending=0;
    if(mounted)setState(()=>status='Remote access disabled');}
  Future<void> forget() async {await stop();await storage.delete(key:'token');if(mounted)setState((){token.clear();paired=false;});}
  void handle(dynamic raw){
    if(raw is! String||raw.length>16384)return;
    dynamic m;try{m=jsonDecode(raw);}catch(_){return;}if(m is! Map<String,dynamic>)return;
    if(m['type']=='hello'){if(m['version']!=1){unawaited(stop());return;}setState(()=>status='Online');state();return;}
    if(m['type']=='ack'&&m['seq']==outstanding){outstanding=null;return;}
    if(m['type']!='command')return;
    if(pending>=32){result(m,error:'Gateway queue full');return;}
    final epoch=generation;pending++;
    tail=tail.then((_) async {if(epoch!=generation||!active)return;try{await execute(m,epoch);}finally{if(epoch==generation)pending--;}});
  }
  void result(Map<String,dynamic> m,{Object? data,String? error})=>send({'type':'result','id':m['id'],'requester':m['requester'],'ok':error==null,'data':data,'error':error});
  Future<void> execute(Map<String,dynamic> m,int epoch) async {
    try{
      final id=m['device'] as String,op=m['op'] as String;
      if(!approved.containsKey(id))throw StateError('Device not locally approved');
      if(op=='write'&&!writable.contains(id))throw StateError('Writes not locally approved');
      if(op=='discover'){
        final services=await UniversalBle.discoverServices(id);
        if(epoch==generation)result(m,data:[for(final s in services){'uuid':s.uuid,'characteristics':[for(final c in s.characteristics){'uuid':c.uuid,'properties':c.properties.map((p)=>p.name).toList()}]}]);return;
      }
      final service=m['service'] as String,ch=m['characteristic'] as String,key='$id|${norm(ch)}';
      Object? data;
      switch(op){
        case 'read':data=hex(await UniversalBle.read(id,service,ch));break;
        case 'write':
          final bytes=unhex(m['hex'] as String);if(bytes.isEmpty||bytes.length>512)throw FormatException('Invalid write');
          await UniversalBle.write(id,service,ch,bytes,withoutResponse:m['withResponse']!=true);break;
        case 'subscribe':
          if(routes.containsKey(key)&&routes[key]!=service)throw StateError('Ambiguous characteristic UUID');
          routes[key]=service;
          try{await UniversalBle.subscribeNotifications(id,service,ch);}catch(_){routes.remove(key);rethrow;}break;
        case 'unsubscribe':await UniversalBle.unsubscribe(id,service,ch);routes.remove(key);break;
        default:throw StateError('Unsupported command');
      }
      if(epoch==generation)result(m,data:data);
    }catch(e){if(epoch==generation)result(m,error:e.toString().substring(0,e.toString().length.clamp(0,300).toInt()));}
  }
  Future<void> scan() async {
    if(scanning||busy)return;setState(()=>scanning=true);
    try{
      if(Platform.isAndroid){await [Permission.bluetoothScan,Permission.bluetoothConnect,Permission.locationWhenInUse].request();}
      await UniversalBle.startScan();await Future<void>.delayed(const Duration(seconds:5));
    }catch(e){if(mounted)setState(()=>status='Scan failed: $e');}
    finally{try{await UniversalBle.stopScan();}catch(_){}if(mounted)setState(()=>scanning=false);}
  }
  Future<void> connect(BleDevice d) async {
    if(busy||approved.length>=8)return;setState(()=>busy=true);
    try{await UniversalBle.connect(d.deviceId);approved[d.deviceId]=d;state();}
    catch(e){if(mounted)setState(()=>status='BLE connect failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> disconnect(String id) async {
    approved.remove(id);writable.remove(id);state();
    // Serialize disconnect behind in-flight commands; queued commands recheck approval.
    tail=tail.then((_)async{try{await UniversalBle.disconnect(id);}catch(_){}routes.removeWhere((k,v)=>k.startsWith('$id|'));});await tail;
  }
  @override void dispose(){active=false;retry?.cancel();batch?.cancel();socket?.close();for(final id in approved.keys){unawaited(UniversalBle.disconnect(id));}endpoint.dispose();token.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Mudra Bridge')),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560),child:ListView(padding:const EdgeInsets.all(24),children:[
    Text(status,style:Theme.of(context).textTheme.headlineSmall),
    const Text('Link this computer to your web account, then connect and approve a nearby device. Keep this application running.'),
    const SizedBox(height:16),TextField(controller:endpoint,enabled:!active,decoration:const InputDecoration(labelText:'HTTPS relay origin')),
    if(!paired)TextField(controller:token,obscureText:true,enabled:!active,decoration:const InputDecoration(labelText:'Gateway credential from website')),
    Wrap(spacing:8,children:[FilledButton(onPressed:active?null:()=>unawaited(start()),child:const Text('Enable remote access')),OutlinedButton(onPressed:active?()=>unawaited(stop()):null,child:const Text('Stop')),TextButton(onPressed:()=>unawaited(forget()),child:const Text('Forget account'))]),
    const Divider(),Text('Connected devices · ${approved.length}'),
    for(final d in approved.values)Card(child:Column(children:[ListTile(title:Text(d.name??'BLE device'),subtitle:Text(d.deviceId),trailing:IconButton(icon:const Icon(Icons.close),onPressed:()=>unawaited(disconnect(d.deviceId)))),SwitchListTile(title:const Text('Allow remote GATT writes'),subtitle:const Text('Only enable for devices you are authorized to control.'),value:writable.contains(d.deviceId),onChanged:(v){if(v){writable.add(d.deviceId);}else{writable.remove(d.deviceId);}state();})])),
    OutlinedButton(onPressed:scanning||busy?null:()=>unawaited(scan()),child:Text(scanning?'Scanning…':'Scan nearby BLE devices')),
    for(final d in devices.values.where((d)=>!approved.containsKey(d.deviceId)))ListTile(title:Text(d.name??'Unnamed BLE device'),subtitle:Text(d.deviceId),trailing:TextButton(onPressed:busy?null:()=>unawaited(connect(d)),child:const Text('Connect'))),
    const Divider(),Text('Dropped live notifications: $dropped · queued: ${frames.length}'),
  ]))));
}
