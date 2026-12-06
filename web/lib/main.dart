import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web/web.dart' as browser;

void main()=>runApp(MaterialApp(title:'Mudra Web',debugShowCheckedModeBanner:false,theme:ThemeData(colorSchemeSeed:const Color(0xff315a82),useMaterial3:true,brightness:Brightness.dark),home:const Console()));
class Console extends StatefulWidget {
  const Console({super.key});
  @override State<Console> createState()=>_ConsoleState();
}
class _ConsoleState extends State<Console>{
  final service=TextEditingController(),characteristic=TextEditingController(),command=TextEditingController();
  final email=TextEditingController(),password=TextEditingController(),recovery=TextEditingController();
  final entries=<String>[],gateways=<Map<String,dynamic>>[],notifications=<Map<String,dynamic>>[];
  final pending=<String>{};
  final deviceActions=<String,Map<String,String>>{};
  String? connectionNotice,privateUiNotice; WebSocketChannel? ws;StreamSubscription<dynamic>? subscription;Timer? retry,refresh;
  bool authBusy=false,creating=false,resetting=false,pairBusy=false,privateUi=false;
  final accountMode=Uri.base.queryParameters['account']=='1';
  bool openPrivate(){if(privateUi&&signedIn&&pairId==null&&!accountMode){browser.window.location.replace('/lab/');return true;}return false;}
  String? pairId=Uri.base.queryParameters['pair'];
  Map<String,dynamic>? pairInfo;
  bool installerBusy=false;
  String? installerNotice,releaseRevision;
  final releases=<String,Map<String,dynamic>>{};
  Timer? releaseTimer;
  bool checkingRelease=false;
  String? pairError;
  String? login,claimed,device;String status='Checking session';int counter=0,frames=0,drops=0;bool signedIn=false,withResponse=true,loading=true,disposed=false;
  @override void initState(){super.initState();if(pairId!=null&&!RegExp(r'^[a-f0-9]{64}$').hasMatch(pairId!))pairId=null;unawaited(init());unawaited(checkReleases());releaseTimer=Timer.periodic(const Duration(seconds:20),(_)=>unawaited(checkReleases()));refresh=Timer.periodic(const Duration(milliseconds:100),(_){if(mounted&&claimed!=null)setState((){});});}
  Uri api(String path)=>Uri.base.resolve(path);
  Future<void> init()async{
    try{
      final r=await http.get(api('/api/me')).timeout(const Duration(seconds:15));
      if(!mounted)return;
      if(r.statusCode==200){final data=jsonDecode(r.body);setState((){login=data['login'];privateUi=data['privateUi']==true;privateUiNotice=data['privateUiNotice']?.toString();signedIn=true;loading=false;});if(openPrivate())return;connect();if(pairId!=null&&pairInfo==null&&!pairBusy)unawaited(loadPair());}
      else{clearConnection();setState((){loading=false;status=r.statusCode==401?'Sign in to your account':'Service unavailable (${r.statusCode})';});}
    }catch(_){if(mounted)setState((){loading=false;status='Relay unavailable';});}
  }
  void clearConnection(){
    retry?.cancel();final old=ws;ws=null;subscription?.cancel();old?.sink.close();
    claimed=null;device=null;pending.clear();deviceActions.clear();connectionNotice=null;gateways.clear();notifications.clear();entries.clear();frames=0;drops=0;signedIn=false;login=null;
  }
  Future<void> submitEmail()async{
    if(authBusy||loading)return;
    final op=resetting?'reset':creating?'register':'login';
    setState(()=>authBusy=true);
    try{
      final r=await http.post(api('/auth/$op'),headers:{'Content-Type':'application/json'},body:jsonEncode({'email':email.text.trim(),'password':password.text,if(resetting)'recovery':recovery.text.trim()})).timeout(const Duration(seconds:30));
      if(!mounted)return;
      final data=jsonDecode(r.body) as Map<String,dynamic>;
      if(r.statusCode!=200){setState(()=>status=data['error']?.toString()??'Authentication failed');return;}
      if(data['recovery'] is String){
        var saved=false;
        await showDialog<void>(context:context,barrierDismissible:false,builder:(c)=>StatefulBuilder(builder:(c,setDialog)=>PopScope(canPop:false,child:AlertDialog(
          title:const Text('Save your recovery code'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Save this private code in your password manager. It is shown only once and is required to reset your password. No reset email is sent.'),
            const SizedBox(height:16),SelectableText(data['recovery'],style:const TextStyle(fontFamily:'monospace')),
            CheckboxListTile(value:saved,onChanged:(v)=>setDialog(()=>saved=v??false),title:const Text('I saved my recovery code'),contentPadding:EdgeInsets.zero),
          ])),actions:[FilledButton(onPressed:saved?()=>Navigator.of(c).pop():null,child:const Text('Continue'))]))));
      }
      if(!mounted)return;
      setState((){login=data['login'];privateUi=data['privateUi']==true;privateUiNotice=data['privateUiNotice']?.toString();signedIn=true;creating=false;resetting=false;status='Connecting relay';});if(openPrivate())return;connect();if(pairId!=null)unawaited(loadPair());
    }catch(_){if(mounted)setState(()=>status='Could not complete the request. Try again.');}
    finally{password.clear();recovery.clear();if(mounted)setState(()=>authBusy=false);}
  }
  void clearPair(){
    if(!mounted)return;
    setState((){pairId=null;pairInfo=null;pairError=null;});
    browser.window.history.replaceState(null,'','/');
  }
  Future<void> loadPair() async {
    if(!signedIn||pairId==null||pairBusy)return;
    setState(()=>pairBusy=true);
    try{
      final r=await http.post(api('/auth/pair/info'),headers:{'Content-Type':'application/json'},body:jsonEncode({'id':pairId})).timeout(const Duration(seconds:15));
      final m=jsonDecode(r.body) as Map<String,dynamic>;
      if(!mounted)return;
      setState((){if(r.statusCode==200){pairInfo=m;pairError=null;}else{pairError=m['error']?.toString()??'Link expired';}});
    }catch(_){if(mounted)setState(()=>pairError='Unable to load this link.');}
    finally{if(mounted)setState(()=>pairBusy=false);}
  }
  Future<void> approvePair() async {
    if(!signedIn||pairId==null||pairBusy||pairInfo==null)return;
    setState(()=>pairBusy=true);
    try{
      final r=await http.post(api('/auth/pair/approve'),headers:{'Content-Type':'application/json'},body:jsonEncode({'id':pairId})).timeout(const Duration(seconds:15));
      final m=jsonDecode(r.body) as Map<String,dynamic>;
      if(!mounted)return;
      if(r.statusCode==200){clearPair();if(openPrivate())return;setState(()=>status='Computer linked. Waiting for Mudra Bridge.');}
      else setState(()=>pairError=m['error']?.toString()??'Could not link computer');
    }catch(_){if(mounted)setState(()=>pairError='Unable to link computer.');}
    finally{if(mounted)setState(()=>pairBusy=false);}
  }
  void connect(){if(disposed||!signedIn||ws!=null)return;
    final uri=api('/ws/browser').replace(scheme:Uri.base.scheme=='https'?'wss':'ws');
    final channel=WebSocketChannel.connect(uri);ws=channel;
    setState(()=>status='Connecting relay');
    subscription=channel.stream.listen((raw){if(ws==channel)receive(raw);},onError:(_)=>lost(channel),onDone:()=>lost(channel),cancelOnError:true);
    unawaited(channel.ready.catchError((Object _){lost(channel);}));
  }
  void lost(WebSocketChannel c){if(ws!=c)return;ws=null;claimed=null;device=null;pending.clear();deviceActions.clear();if(mounted)setState(()=>status='Disconnected; retrying');retry?.cancel();if(!disposed&&signedIn)retry=Timer(const Duration(seconds:4),()=>unawaited(init()));}
  void send(Map<String,dynamic> m){try{ws?.sink.add(jsonEncode(m));}catch(_){log('Send failed');}}
  void log(String v){entries.insert(0,v);if(entries.length>100)entries.removeLast();if(mounted)setState((){});}
  void receive(dynamic raw){
    dynamic m;try{m=jsonDecode(raw as String);}catch(_){return;}if(m is! Map<String,dynamic>)return;
    switch(m['type']){
      case 'hello':setState(()=>status='Relay connected');break;
      case 'gateways':
        setState((){gateways..clear()..addAll((m['gateways'] as List).cast<Map<String,dynamic>>());
          final matches=gateways.where((g)=>g['id']==claimed&&g['online']==true);
          if(claimed!=null&&(matches.isEmpty||matches.first['controlled']!=true)){claimed=null;device=null;pending.clear();deviceActions.clear();}
          else if(device!=null&&matches.isNotEmpty&&!(matches.first['devices'] as List).any((d)=>d['id']==device)){device=null;pending.clear();}
        });break;
      case 'claimed':setState((){claimed=m['gateway'];device=null;deviceActions.clear();connectionNotice=null;notifications.clear();frames=0;drops=0;});break;
      case 'result':
      case 'error':
        final action=deviceActions.remove(m['id']);
        if(action!=null&&action['gateway']==claimed){
          if(m['type']=='result'&&m['ok']==true){
            setState((){
              if(action['op']=='connect')device=action['device'];
              if(action['op']=='disconnect'&&device==action['device'])device=null;
              connectionNotice=action['op']=='scan'?'Discovery refreshed':action['op']=='connect'?'Device connected':'Device disconnected';
            });
          }else{setState(()=>connectionNotice=m['error']?.toString()??'Device operation failed');}
        }
        pending.remove(m['id']);log(jsonEncode(m));break;
      case 'batch':
        if(m['gateway']==claimed){for(final f in (m['frames'] as List).cast<Map<String,dynamic>>()){notifications.insert(0,f);frames++;}if(notifications.length>250)notifications.removeRange(250,notifications.length);drops=(m['dropped'] as int?)??drops;}
        send({'type':'ack','gateway':m['gateway'],'seq':m['seq']});break;
    }
  }
  Future<void> revoke(String id)async{final r=await http.delete(api('/api/gateways/$id'));if(r.statusCode!=200)log('Revoke failed: ${r.statusCode}');}
  Future<void> logout()async{
    if(authBusy)return;setState(()=>authBusy=true);
    try{
      final r=await http.post(api('/api/logout')).timeout(const Duration(seconds:10));
      if(!mounted)return;
      if(r.statusCode!=200&&r.statusCode!=401){setState(()=>status='Could not sign out. Try again.');return;}
      clearConnection();setState(()=>status='Sign in to your account');
    }catch(_){if(mounted)setState(()=>status='Could not sign out. Try again.');}
    finally{if(mounted)setState(()=>authBusy=false);}
  }
  void deviceAction(String op,{String? id}){
    if(claimed==null||deviceActions.isNotEmpty||pending.isNotEmpty)return;
    final selected=claimed!;
    final matches=gateways.where((g)=>g['id']==selected&&g['remoteDiscovery']==true&&g['online']==true);
    if(matches.isEmpty)return;
    final requestId='r${++counter}';
    setState((){
      deviceActions[requestId]={'gateway':selected,'op':op,if(id!=null)'device':id};
      connectionNotice=op=='scan'?'Scanning for Mudra devices…':op=='connect'?'Connecting…':'Disconnecting…';
    });
    send({'type':'command','id':requestId,'gateway':selected,'op':op,if(id!=null)'device':id});
    Timer(const Duration(seconds:60),(){
      if(deviceActions.remove(requestId)!=null&&mounted)setState(()=>connectionNotice='Request timed out. Check the actual device connection state before retrying.');
    });
  }
  void request(String op){
    if(claimed==null||device==null||pending.length>=16||deviceActions.isNotEmpty)return;
    final id='r${++counter}';pending.add(id);
    send({'type':'command','id':id,'gateway':claimed,'device':device,'op':op,'service':service.text.trim(),'characteristic':characteristic.text.trim(),'hex':command.text.replaceAll(RegExp(r'\s+'),''),'withResponse':withResponse});
    log('Sent $op ($id)');
    Timer(const Duration(seconds:30),(){if(pending.remove(id)&&mounted)log('$id timed out; outcome unknown. Do not blindly retry writes.');});
  }
  void release(){if(claimed!=null)send({'type':'release','gateway':claimed});setState((){claimed=null;device=null;pending.clear();deviceActions.clear();connectionNotice=null;});}
  @override void dispose(){disposed=true;releaseTimer?.cancel();retry?.cancel();refresh?.cancel();subscription?.cancel();ws?.sink.close();email.dispose();password.dispose();recovery.dispose();service.dispose();characteristic.dispose();command.dispose();super.dispose();}
  Future<void> checkReleases()async{
    if(checkingRelease||!mounted)return;
    checkingRelease=true;
    try{
      final response=await http.get(api('/download/status')).timeout(const Duration(seconds:15));
      if(!mounted)return;
      if(response.statusCode!=200){setState(()=>releases.clear());return;}
      final m=jsonDecode(response.body) as Map<String,dynamic>;
      final rev=m['revision'];
      if(rev is! String||!RegExp(r'^[a-f0-9]{40}$').hasMatch(rev))throw FormatException('Invalid release version');
      final data=m['installers'] as Map<String,dynamic>;
      setState((){
        releaseRevision=rev;
        releases.clear();
        for(final p in ['windows','macos','windows-signed','windows-test-signed']){
          final entry=data[p];
          if(entry is Map<String,dynamic>)releases[p]=entry;
        }
      });
    }catch(_){if(mounted)setState(()=>releases.clear());}
    finally{checkingRelease=false;}
  }
  String get windowsPlatform=>releases['windows-signed']?['status']=='ready'?'windows-signed':releases['windows-test-signed']?['status']=='ready'?'windows-test-signed':'windows';
  String get windowsSignature=>windowsPlatform=='windows-signed'?'signed publisher':windowsPlatform=='windows-test-signed'?'self-signed test certificate':'unsigned demo';
  String get releaseLabel=>releaseRevision?.substring(0,12)??'Checking release';
  String releaseStatus(String platform){
    final state=releases[platform]?['status'];
    return state=='ready'?'Build $releaseLabel · ready':state=='building'?'Build $releaseLabel · not published yet':'Checking availability…';
  }
  Future<void> downloadInstaller(String platform)async{
    if(installerBusy)return;
    final rev=releaseRevision,asset=releases[platform];
    if(rev==null||asset==null||asset['status']!='ready')return;
    final path='/download/$platform/$rev';
    setState((){installerBusy=true;installerNotice='Checking build ${rev.substring(0,12)}…';});
    try{
      final check=await http.head(api(path)).timeout(const Duration(seconds:15));
      if(!mounted)return;
      if(check.statusCode!=200||check.headers['x-mudra-revision']!=rev){
        setState(()=>installerNotice='This build is no longer available. Refreshing release status.');
        unawaited(checkReleases());return;
      }
      final link=browser.document.createElement('a') as browser.HTMLAnchorElement;
      link.href=api(path).toString();
      link.download=asset['filename'] as String;
      browser.document.body?.appendChild(link);link.click();link.remove();
      setState(()=>installerNotice='Downloading ${asset['filename']}');
    }catch(_){if(mounted)setState(()=>installerNotice='Could not start the download. Please try again.');}
    finally{if(mounted)setState(()=>installerBusy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Mudra / Web'),actions:[if(signedIn)TextButton(onPressed:()=>unawaited(logout()),child:Text('Sign out · $login'))]),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1120),child:ListView(padding:const EdgeInsets.all(24),children:[
    Text(signedIn?'Device workspace':'Your devices, anywhere.',style:Theme.of(context).textTheme.headlineMedium),Text(status),const SizedBox(height:24),
    if(pairId==null)Wrap(spacing:12,runSpacing:8,children:[
      FilledButton.icon(onPressed:installerBusy||releases[windowsPlatform]?['status']!='ready'?null:()=>unawaited(downloadInstaller(windowsPlatform)),icon:const Icon(Icons.desktop_windows),label:const Text('Install Windows Bridge')),
      FilledButton.icon(onPressed:installerBusy||releases['macos']?['status']!='ready'?null:()=>unawaited(downloadInstaller('macos')),icon:const Icon(Icons.laptop_mac),label:const Text('Install macOS Bridge')),
    ]),
    if(pairId==null)const Padding(padding:EdgeInsets.only(top:8,bottom:16),child:Text('Install the bridge only on the computer near your Mudra.')),
    if(pairId==null)Text('Windows: ${releaseStatus(windowsPlatform)} · $windowsSignature'),
    if(pairId==null)Text('macOS: ${releaseStatus('macos')}'),
    if(pairId==null&&windowsPlatform=='windows-test-signed')const Text('The demo certificate is not publicly trusted. Windows security warnings may still appear.'),
    if(pairId==null)const SizedBox(height:8),
    if(pairId==null&&installerNotice!=null)Padding(padding:const EdgeInsets.only(bottom:12),child:Text(installerNotice!)),
    if(loading)const Center(child:Padding(padding:EdgeInsets.all(24),child:CircularProgressIndicator())),
    if(!signedIn&&!loading)Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:420),child:Card(child:Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(resetting?'Reset password':creating?'Create your account':'Welcome to Mudra',style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:16),
      TextField(controller:email,enabled:!authBusy,keyboardType:TextInputType.emailAddress,autofillHints:const [AutofillHints.email],decoration:const InputDecoration(labelText:'Email',border:OutlineInputBorder())),
      const SizedBox(height:12),
      if(resetting)...[
        const Text('Enter the recovery code you saved when creating your account.'),
        const SizedBox(height:8),
        TextField(controller:recovery,enabled:!authBusy,obscureText:true,decoration:const InputDecoration(labelText:'Recovery code',border:OutlineInputBorder())),
        const SizedBox(height:12),
      ],
      TextField(controller:password,enabled:!authBusy,obscureText:true,autofillHints:[creating||resetting?AutofillHints.newPassword:AutofillHints.password],decoration:InputDecoration(labelText:resetting?'New password':'Password',border:const OutlineInputBorder()),onSubmitted:(_){if(!loading&&!authBusy)unawaited(submitEmail());}),
      if(!creating&&!resetting)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:authBusy?null:()=>setState((){resetting=true;password.clear();}),child:const Text('Forgot password?'))),
      const SizedBox(height:12),
      const Text('You will stay signed in on this browser for up to 90 days.',style:TextStyle(fontSize:12)),
      const SizedBox(height:8),
      FilledButton(onPressed:loading||authBusy?null:()=>unawaited(submitEmail()),child:Text(resetting?'Reset password':creating?'Create account':'Sign in')),
      TextButton(onPressed:authBusy?null:()=>setState((){creating=!creating&&!resetting;resetting=false;password.clear();recovery.clear();}),child:Text(creating||resetting?'Back to sign in':'New here? Create account')),
      if(authBusy)const LinearProgressIndicator(),
    ]))))),
    if(signedIn)...[
      if(privateUiNotice!=null)Padding(padding:const EdgeInsets.only(bottom:12),child:Text(privateUiNotice!)),
      if(pairId!=null)Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Link this computer',style:Theme.of(context).textTheme.titleLarge),
        if(pairInfo!=null)...[Text(pairInfo!['name'].toString()),Text('Code: '+pairInfo!['code'].toString()),const Text('Check that the code matches Mudra Bridge on your computer. Linking allows this account to discover, connect to and control nearby Mudra bands through that computer.'),],
        if(pairError!=null)Text(pairError!),
        if(pairBusy)const LinearProgressIndicator(),
        Wrap(spacing:8,children:[FilledButton(onPressed:pairBusy||pairInfo==null?null:()=>unawaited(approvePair()),child:const Text('Link & allow control')),TextButton(onPressed:pairBusy?null:clearPair,child:const Text('Cancel'))]),
      ]))),
      if(privateUi&&pairId==null)FilledButton(onPressed:()=>browser.window.location.replace('/lab/'),child:const Text('Open Mudra Link')),
      Text('Your computers',style:Theme.of(context).textTheme.titleLarge),
      if(gateways.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No computers connected yet. Install Mudra Bridge, open it and sign in to your account.')),
      for(final g in gateways)Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text(g['name'],style:Theme.of(context).textTheme.titleMedium)),Icon(Icons.circle,size:12,color:g['online']==true?Colors.greenAccent:Colors.grey),const SizedBox(width:8),Text(g['online']==true?'Online':'Offline')]),
        if(g['online']==true)Text(g['revision']==null?'Legacy bridge · install current build':g['revision']==releaseRevision?'Build $releaseLabel · matches website':'Build '+(g['revision'] as String).substring(0,12)+' · differs from website',style:Theme.of(context).textTheme.bodySmall),
        Wrap(spacing:8,children:[if(claimed==g['id'])OutlinedButton(onPressed:release,child:const Text('Release control'))else FilledButton(onPressed:g['online']==true&&claimed==null?()=>send({'type':'claim','gateway':g['id']}):null,child:Text(g['controlled']==true?'In use':'Use this computer')),TextButton(onPressed:()async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Revoke gateway?'),content:const Text('This disconnects the gateway and invalidates its credential.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Revoke'))]));if(yes==true)await revoke(g['id']);},child:const Text('Revoke'))]),
        if(claimed==g['id'])...[
          const Divider(),
          Row(children:[Expanded(child:Text('Available Mudra devices',style:Theme.of(context).textTheme.titleMedium)),
            IconButton(tooltip:'Refresh devices',onPressed:g['remoteDiscovery']==true&&deviceActions.isEmpty&&pending.isEmpty?()=>deviceAction('scan'):null,icon:const Icon(Icons.refresh))]),
          if(g['remoteDiscovery']!=true)const Text('Open Mudra Bridge and enable your linked computer.'),
          if(g['scanning']==true)const LinearProgressIndicator(),
          if(connectionNotice!=null)Text(connectionNotice!),
          if(g['discoveryError']!=null)Text(g['discoveryError'].toString()),
          if(g['remoteDiscovery']==true&&(g['available'] as List? ?? []).isEmpty&&(g['devices'] as List).isEmpty&&g['scanning']!=true)
            const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('No Mudra devices found. Power on your band and refresh.')),
          for(final d in (g['available'] as List? ?? []))Card(child:ListTile(
            leading:const Icon(Icons.bluetooth),title:Text(d['name']),
            subtitle:Text([if(d['system']==true)'System device',if(d['rssi']!=null)'${d['rssi']} dBm',d['id']].join(' · ')),
            trailing:g['connecting']==d['id']?const SizedBox(width:22,height:22,child:CircularProgressIndicator(strokeWidth:2)):
              FilledButton(onPressed:deviceActions.isEmpty&&pending.isEmpty?()=>deviceAction('connect',id:d['id']):null,child:const Text('Connect')),
          )),
          if((g['devices'] as List).isNotEmpty)Text('Connected devices',style:Theme.of(context).textTheme.titleMedium),
        ],
        for(final d in g['devices'] as List)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.bluetooth_connected),title:Text(d['name']),subtitle:Text(d['writable']==true?'Connected · Read / write':'Connected · Read only'),selected:claimed==g['id']&&device==d['id'],onTap:claimed==g['id']?()=>setState(()=>device=d['id']):null,
          trailing:claimed==g['id']?Wrap(spacing:6,children:[
            TextButton(onPressed:()=>setState(()=>device=d['id']),child:const Text('Open')),
            if(g['remoteDiscovery']==true)IconButton(tooltip:'Disconnect device',onPressed:deviceActions.isEmpty&&pending.isEmpty?()=>deviceAction('disconnect',id:d['id']):null,icon:const Icon(Icons.link_off)),
          ]):null),

      ]))),
      if(device!=null)...[
        const SizedBox(height:24),Text('GATT console',style:Theme.of(context).textTheme.titleLarge),
        const Text('Generic development console. Discover services before selecting a characteristic. Writes require local approval.'),
        Wrap(spacing:8,children:[OutlinedButton(onPressed:()=>request('discover'),child:const Text('Discover services'))]),
        TextField(controller:service,decoration:const InputDecoration(labelText:'Service UUID')),
        TextField(controller:characteristic,decoration:const InputDecoration(labelText:'Characteristic UUID')),
        TextField(controller:command,decoration:const InputDecoration(labelText:'Command hex')),
        SwitchListTile(value:withResponse,onChanged:(v)=>setState(()=>withResponse=v),title:const Text('Write with response')),
        Wrap(spacing:8,children:[for(final op in ['read','write','subscribe','unsubscribe'])OutlinedButton(onPressed:()=>request(op),child:Text(op))]),
        const SizedBox(height:24),Text('Live notifications · $frames received · $drops gateway drops',style:Theme.of(context).textTheme.titleMedium),
        const Text('Live preview only — not a lossless recording.'),
        for(final n in notifications.take(20))SelectableText('${n['sequence']} · ${n['characteristic']} · ${n['hex']}',style:const TextStyle(fontFamily:'monospace',fontSize:12)),
      ],
      const SizedBox(height:24),Text('Command history',style:Theme.of(context).textTheme.titleLarge),
      for(final e in entries.take(30))SelectableText(e,style:const TextStyle(fontSize:12)),
    ]
  ]))));
}
