import 'package:flutter/material.dart';

/// Only local authorization and connection status. All BLE UI is in the browser.
class BridgeScreen extends StatelessWidget {
  const BridgeScreen({super.key,required this.buildLabel,required this.status,
    required this.linked,required this.enabled,required this.online,required this.loading,
    required this.linking,required this.working,this.email,this.pairingCode,
    this.onPrimary,this.onCancel,this.onUnlink});
  final String buildLabel,status;
  final String? email,pairingCode;
  final bool linked,enabled,online,loading,linking,working;
  final VoidCallback? onPrimary,onCancel,onUnlink;

  @override Widget build(BuildContext context){
    final theme=Theme.of(context);
    final colors=theme.colorScheme;
    final label=loading?'Loading…':linking?'Waiting for browser…':working?'Working…':
      !linked?'Sign in with browser':!enabled?'Enable and open Mudra Web':'Open Mudra Web';
    return Scaffold(body:SafeArea(child:LayoutBuilder(builder:(context,constraints)=>
      SingleChildScrollView(child:ConstrainedBox(
        constraints:BoxConstraints(minHeight:constraints.maxHeight),
        child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:380),
          child:Padding(padding:const EdgeInsets.all(32),child:Column(mainAxisSize:MainAxisSize.min,children:[
            Icon(Icons.bluetooth,size:48,color:colors.primary),
            const SizedBox(height:18),
            Text('Mudra Bridge',style:theme.textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w600)),
            const SizedBox(height:12),
            Row(mainAxisSize:MainAxisSize.min,children:[
              Icon(online?Icons.check_circle_outline:Icons.circle_outlined,size:16,color:online?Colors.green:colors.onSurfaceVariant),
              const SizedBox(width:7),Flexible(child:Text(status,textAlign:TextAlign.center,style:theme.textTheme.bodyMedium)),
            ]),
            if((!loading&&!linked&&!linking)||(linked&&!enabled))...[
              const SizedBox(height:12),
              Text('Allow your linked Mudra account to discover, connect to and control nearby Mudra bands from the web.',textAlign:TextAlign.center,style:theme.textTheme.bodySmall),
            ],
            if(pairingCode!=null)...[
              const SizedBox(height:18),
              Text('Confirm this code in your browser',style:theme.textTheme.bodySmall),
              SelectableText(pairingCode!,style:theme.textTheme.headlineMedium?.copyWith(letterSpacing:4,fontWeight:FontWeight.w600)),
            ],
            const SizedBox(height:24),
            SizedBox(width:double.infinity,height:48,child:FilledButton(onPressed:loading||linking||working?null:onPrimary,child:Text(label))),
            if(linking&&onCancel!=null)TextButton(onPressed:onCancel,child:const Text('Cancel')),
            const SizedBox(height:18),
            if(email!=null)Text(email!,textAlign:TextAlign.center,style:theme.textTheme.bodySmall),
            Text('Build $buildLabel',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
            if(linked&&!working&&!linking&&onUnlink!=null)TextButton(onPressed:onUnlink,child:const Text('Unlink computer')),
          ])),
        )),
      )),
    )));
  }
}
