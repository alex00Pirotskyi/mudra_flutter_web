import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudra_bridge/bridge_screen.dart';

void main(){
  Widget screen({bool linked=true,bool enabled=true,bool linking=false,String? code,VoidCallback? action})=>MaterialApp(home:BridgeScreen(
    buildLabel:'test123',status:linked?'Online':'Not linked',linked:linked,enabled:enabled,
    online:linked&&enabled,loading:false,linking:linking,working:false,pairingCode:code,
    onPrimary:action,onUnlink:(){},
  ));
  testWidgets('linked bridge has one primary web action and no device controls',(t)async{
    var clicks=0;
    await t.pumpWidget(screen(action:()=>clicks++));
    expect(find.byType(FilledButton),findsOneWidget);
    expect(find.text('Open Mudra Web'),findsOneWidget);
    expect(find.text('Build test123'),findsOneWidget);
    expect(find.byType(SwitchListTile),findsNothing);
    expect(find.byType(ExpansionTile),findsNothing);
    expect(find.text('Available Mudra devices'),findsNothing);
    await t.tap(find.text('Open Mudra Web'));expect(clicks,1);
  });
  testWidgets('first link explains control and shows browser matching code',(t)async{
    await t.pumpWidget(screen(linked:false,enabled:false));
    expect(find.text('Sign in with browser'),findsOneWidget);
    expect(find.textContaining('discover, connect to and control'),findsOneWidget);
    await t.pumpWidget(screen(linked:false,enabled:false,linking:true,code:'123ABC'));
    expect(find.text('123ABC'),findsOneWidget);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed,isNull);
  });
  testWidgets('old unapproved link requires explicit enable action',(t)async{
    await t.pumpWidget(screen(linked:true,enabled:false));
    expect(find.text('Enable and open Mudra Web'),findsOneWidget);
    expect(find.textContaining('discover, connect to and control'),findsOneWidget);
  });
}
