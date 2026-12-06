import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

void main()=>runApp(MaterialApp(title:'Mudra Web',debugShowCheckedModeBanner:false,theme:ThemeData(colorSchemeSeed:const Color(0xff315a82),useMaterial3:true,brightness:Brightness.dark),home:const Console()));
class Console extends StatefulWidget {
  const Console({super.key});
  @override State<Console> createState()=>_ConsoleState();
}
class _ConsoleState extends State<Console>{
  final name=TextEditingController(text:'My workstation'),service=TextEditingController(),characteristic=TextEditingController(),command=TextEditingController();
  final email=TextEditingController(),password=TextEditingController();
  final entries=<String>[],gateways=<Map<String,dynamic>>[],notifications=<Map<String,dynamic>>[];
  final pending=<String>{}; WebSocketChannel? ws;StreamSubscription<dynamic>? subscription;Timer? retry,refresh,sessionRefresh;
  StreamSubscription<User?>? authSubscription;
  bool authReady=false,authBusy=false,creating=false,verifyRequired=false,sessionBusy=false;
  String? sessionUid;
  int authEpoch=0;
  String? login,claimed,device;String status='Checking session';int counter=0,frames=0,drops=0;bool signedIn=false,withResponse=true,loading=true,disposed=false;
  @override void initState(){super.initState();unawaited(init());refresh=Timer.periodic(const Duration(milliseconds:100),(_){if(mounted&&claimed!=null)setState((){});});}
  Uri api(String path)=>Uri.base.resolve(path);
  Future<void> init()async{
    try{
      final r=await http.get(api('/auth/config')).timeout(const Duration(seconds:15));
      if(r.statusCode!=200)throw StateError('Authentication configuration unavailable');
      final c=jsonDecode(r.body) as Map<String,dynamic>;
      await Firebase.initializeApp(options:FirebaseOptions(apiKey:c['apiKey'],appId:c['appId'],messagingSenderId:c['messagingSenderId'],projectId:c['projectId'],authDomain:c['authDomain'],storageBucket:c['storageBucket'],measurementId:c['measurementId']));
      await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
      if(!mounted)return;
      setState((){authReady=true;loading=false;status='Sign in to your account';});
      authSubscription=FirebaseAuth.instance.authStateChanges().listen((u){authEpoch++;unawaited(syncSession());},onError:(_){if(mounted)setState(()=>status='Authentication unavailable');});
      sessionRefresh=Timer.periodic(const Duration(minutes:30),(_)=>unawaited(syncSession(force:true)));
    }catch(_){if(mounted)setState((){loading=false;status='Authentication is not configured or unavailable.';});}
  }
  void clearConnection(){
    retry?.cancel();final old=ws;ws=null;subscription?.cancel();old?.sink.close();
    claimed=null;device=null;pending.clear();gateways.clear();notifications.clear();entries.clear();frames=0;drops=0;signedIn=false;sessionUid=null;login=null;
  }
  Future<void> syncSession({bool force=false})async{
    if(!mounted||!authReady||sessionBusy)return;
    sessionBusy=true;final epoch=authEpoch;
    try{
      final u=FirebaseAuth.instance.currentUser;
      if(u==null||!u.emailVerified){
        clearConnection();
        if(mounted)setState((){verifyRequired=u!=null;status=u==null?'Sign in to your account':'Check your email to verify your account.';});
        return;
      }
      if(sessionUid!=null&&sessionUid!=u.uid)clearConnection();
      final token=await u.getIdToken(force);
      if(token==null)throw StateError('Missing authentication token');
      final r=await http.post(api('/auth/session'),headers:{'Authorization':'Bearer $token'}).timeout(const Duration(seconds:15));
      if(!mounted||epoch!=authEpoch||FirebaseAuth.instance.currentUser?.uid!=u.uid)return;
      if(r.statusCode!=200)throw StateError('Could not establish relay session');
      setState((){login=u.email;sessionUid=u.uid;signedIn=true;verifyRequired=false;status=ws==null?'Connecting relay':status;});
      connect();
    }catch(_){if(mounted&&epoch==authEpoch){clearConnection();setState(()=>status='Could not establish session. Try signing in again.');}}
    finally{sessionBusy=false;if(mounted&&epoch!=authEpoch)unawaited(syncSession());}
  }
  Future<void> authAction(Future<void> Function() action)async{
    if(!authReady||authBusy)return;setState(()=>authBusy=true);
    try{await action();}on FirebaseAuthException catch(e){
      if(mounted)setState(()=>status=switch(e.code){
        'invalid-credential'||'wrong-password'||'user-not-found'=>'Incorrect email or password.',
        'email-already-in-use'=>'An account already exists. Sign in or reset your password.',
        'weak-password'=>'Choose a stronger password.',
        'invalid-email'=>'Enter a valid email address.',
        'too-many-requests'=>'Too many attempts. Try again later.',
        'popup-closed-by-user'=>'Google sign-in cancelled.',
        'popup-blocked'=>'Allow the sign-in popup in your browser.',
        _=>'Sign-in could not be completed. Try again.'
      });
    }catch(_){if(mounted)setState(()=>status='Request failed. Try again.');}
    finally{password.clear();if(mounted)setState(()=>authBusy=false);}
  }
  Future<void> submitEmail()=>authAction(()async{
    final e=email.text.trim(),p=password.text;
    if(creating){
      final result=await FirebaseAuth.instance.createUserWithEmailAndPassword(email:e,password:p);
      await result.user?.sendEmailVerification();
    }else{
      await FirebaseAuth.instance.signInWithEmailAndPassword(email:e,password:p);
    }
  });
  Future<void> google()=>authAction(()async{await FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());});
  Future<void> resetPassword()=>authAction(()async{
    final e=email.text.trim();
    if(!e.contains('@')){setState(()=>status='Enter your email first.');return;}
    try{await FirebaseAuth.instance.sendPasswordResetEmail(email:e);}
    on FirebaseAuthException catch(e){if(e.code!='user-not-found')rethrow;}
    if(mounted)setState(()=>status='If an account exists, a password reset email has been sent.');
  });
  Future<void> checkVerification()=>authAction(()async{
    await FirebaseAuth.instance.currentUser?.reload();
    await syncSession(force:true);
  });
  void connect(){if(disposed||!signedIn||ws!=null)return;
    final uri=api('/ws/browser').replace(scheme:Uri.base.scheme=='https'?'wss':'ws');
    final channel=WebSocketChannel.connect(uri);ws=channel;
    setState(()=>status='Connecting relay');
    subscription=channel.stream.listen((raw){if(ws==channel)receive(raw);},onError:(_)=>lost(channel),onDone:()=>lost(channel),cancelOnError:true);
    unawaited(channel.ready.catchError((Object _){lost(channel);}));
  }
  void lost(WebSocketChannel c){if(ws!=c)return;ws=null;claimed=null;device=null;pending.clear();if(mounted)setState(()=>status='Disconnected; retrying');retry?.cancel();if(!disposed&&signedIn)retry=Timer(const Duration(seconds:4),connect);}
  void send(Map<String,dynamic> m){try{ws?.sink.add(jsonEncode(m));}catch(_){log('Send failed');}}
  void log(String v){entries.insert(0,v);if(entries.length>100)entries.removeLast();if(mounted)setState((){});}
  void receive(dynamic raw){
    dynamic m;try{m=jsonDecode(raw as String);}catch(_){return;}if(m is! Map<String,dynamic>)return;
    switch(m['type']){
      case 'hello':setState(()=>status='Relay connected');break;
      case 'gateways':
        setState((){gateways..clear()..addAll((m['gateways'] as List).cast<Map<String,dynamic>>());
          final matches=gateways.where((g)=>g['id']==claimed&&g['online']==true);
          if(claimed!=null&&(matches.isEmpty||matches.first['controlled']!=true)){claimed=null;device=null;pending.clear();}
          else if(device!=null&&matches.isNotEmpty&&!(matches.first['devices'] as List).any((d)=>d['id']==device)){device=null;pending.clear();}
        });break;
      case 'claimed':setState((){claimed=m['gateway'];device=null;notifications.clear();frames=0;drops=0;});break;
      case 'result':
      case 'error':pending.remove(m['id']);log(jsonEncode(m));break;
      case 'batch':
        if(m['gateway']==claimed){for(final f in (m['frames'] as List).cast<Map<String,dynamic>>()){notifications.insert(0,f);frames++;}if(notifications.length>250)notifications.removeRange(250,notifications.length);drops=(m['dropped'] as int?)??drops;}
        send({'type':'ack','gateway':m['gateway'],'seq':m['seq']});break;
    }
  }
  Future<void> register()async{
    try{final r=await http.post(api('/api/gateways'),headers:{'Content-Type':'application/json'},body:jsonEncode({'name':name.text}));if(!mounted)return;
      if(r.statusCode!=201){log('Registration failed: ${r.statusCode}');return;}
      final m=jsonDecode(r.body);
      await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Pair your local bridge'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Copy this credential into the local bridge. It is displayed only once.'),const SizedBox(height:12),SelectableText(Uri.base.origin),const SizedBox(height:12),SelectableText(m['token'])])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Done'))]));
    }catch(_){log('Registration failed');}
  }
  Future<void> revoke(String id)async{final r=await http.delete(api('/api/gateways/$id'));if(r.statusCode!=200)log('Revoke failed: ${r.statusCode}');}
  Future<void> logout()async{
    if(authBusy)return;setState(()=>authBusy=true);
    try{await http.post(api('/api/logout')).timeout(const Duration(seconds:8));}catch(_){}
    try{await FirebaseAuth.instance.signOut();}finally{if(mounted){clearConnection();setState((){authBusy=false;verifyRequired=false;status='Sign in to your account';});}}
  }
  void request(String op){
    if(claimed==null||device==null||pending.length>=16)return;
    final id='r${++counter}';pending.add(id);
    send({'type':'command','id':id,'gateway':claimed,'device':device,'op':op,'service':service.text.trim(),'characteristic':characteristic.text.trim(),'hex':command.text.replaceAll(RegExp(r'\s+'),''),'withResponse':withResponse});
    log('Sent $op ($id)');
    Timer(const Duration(seconds:30),(){if(pending.remove(id)&&mounted)log('$id timed out; outcome unknown. Do not blindly retry writes.');});
  }
  void release(){if(claimed!=null)send({'type':'release','gateway':claimed});setState((){claimed=null;device=null;pending.clear();});}
  @override void dispose(){disposed=true;retry?.cancel();refresh?.cancel();sessionRefresh?.cancel();authSubscription?.cancel();subscription?.cancel();ws?.sink.close();email.dispose();password.dispose();name.dispose();service.dispose();characteristic.dispose();command.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Mudra / Web'),actions:[if(signedIn)TextButton(onPressed:()=>unawaited(logout()),child:Text('Sign out · $login'))]),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1120),child:ListView(padding:const EdgeInsets.all(24),children:[
    Text(signedIn?'Device workspace':'Your devices, anywhere.',style:Theme.of(context).textTheme.headlineMedium),Text(status),const SizedBox(height:24),
    if(!signedIn)Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:420),child:Card(child:Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(verifyRequired?'Verify your email':creating?'Create your account':'Welcome to Mudra',style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:12),
      if(verifyRequired)...[
        const Text('Open the verification link sent to your email, then return here.'),
        const SizedBox(height:12),
        FilledButton(onPressed:authBusy?null:()=>unawaited(checkVerification()),child:const Text('I verified my email')),
        TextButton(onPressed:authBusy?null:()=>unawaited(authAction(()async{await FirebaseAuth.instance.currentUser?.sendEmailVerification();if(mounted)setState(()=>status='Verification email sent.');})),child:const Text('Resend verification email')),
        TextButton(onPressed:authBusy?null:()=>unawaited(logout()),child:const Text('Use a different account')),
      ]else...[
        OutlinedButton.icon(onPressed:!authReady||authBusy?null:()=>unawaited(google()),icon:const Icon(Icons.account_circle_outlined),label:const Text('Continue with Google')),
        const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('or',textAlign:TextAlign.center)),
        TextField(controller:email,keyboardType:TextInputType.emailAddress,autofillHints:const [AutofillHints.email],decoration:const InputDecoration(labelText:'Email',border:OutlineInputBorder())),
        const SizedBox(height:12),
        TextField(controller:password,obscureText:true,autofillHints:[creating?AutofillHints.newPassword:AutofillHints.password],decoration:const InputDecoration(labelText:'Password',border:OutlineInputBorder()),onSubmitted:(_){if(authReady&&!authBusy)unawaited(submitEmail());}),
        if(!creating)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:!authReady||authBusy?null:()=>unawaited(resetPassword()),child:const Text('Forgot password?'))),
        const SizedBox(height:12),
        FilledButton(onPressed:!authReady||authBusy?null:()=>unawaited(submitEmail()),child:Text(creating?'Create account':'Sign in')),
        TextButton(onPressed:!authReady||authBusy?null:()=>setState(()=>creating=!creating),child:Text(creating?'Already have an account? Sign in':'New here? Create account')),
      ],
      if(authBusy||loading)const LinearProgressIndicator(),
    ]))))),
    if(signedIn)...[
      Text('Gateways',style:Theme.of(context).textTheme.titleLarge),
      Row(children:[Expanded(child:TextField(controller:name,decoration:const InputDecoration(labelText:'New gateway name'))),const SizedBox(width:12),FilledButton(onPressed:()=>unawaited(register()),child:const Text('Add gateway'))]),
      if(gateways.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No registered gateways. Add one and paste its credential into the native bridge.')),
      for(final g in gateways)Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text(g['name'],style:Theme.of(context).textTheme.titleMedium)),Icon(Icons.circle,size:12,color:g['online']==true?Colors.greenAccent:Colors.grey),const SizedBox(width:8),Text(g['online']==true?'Online':'Offline')]),
        Wrap(spacing:8,children:[if(claimed==g['id'])OutlinedButton(onPressed:release,child:const Text('Release control'))else FilledButton(onPressed:g['online']==true&&claimed==null?()=>send({'type':'claim','gateway':g['id']}):null,child:Text(g['controlled']==true?'In use':'Connect remotely')),TextButton(onPressed:()async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Revoke gateway?'),content:const Text('This disconnects the gateway and invalidates its credential.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Revoke'))]));if(yes==true)await revoke(g['id']);},child:const Text('Revoke'))]),
        for(final d in g['devices'] as List)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.bluetooth_connected),title:Text(d['name']),subtitle:Text(d['writable']==true?'Read / write approved':'Read only'),selected:claimed==g['id']&&device==d['id'],onTap:claimed==g['id']?()=>setState(()=>device=d['id']):null),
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
