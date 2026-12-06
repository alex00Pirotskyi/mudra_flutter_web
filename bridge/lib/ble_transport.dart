import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:universal_ble/universal_ble.dart';
import 'discovery.dart';

typedef DeviceFound=void Function(MudraDevice);
typedef ValueReceived=void Function(String id,String service,String characteristic,Uint8List value,int? timestamp);

/// Windows: Universal BLE device watcher, FlutterBluePlus connection and GATT.
/// macOS: FlutterBluePlus discovery, connection and GATT. Keep raw packets.
class BridgeBle {
  BridgeBle({required this.onFound,required this.onDisconnected,required this.onValue});
  final DeviceFound onFound;
  final void Function(String) onDisconnected;
  final ValueReceived onValue;
  final _devices=<String,fbp.BluetoothDevice>{};
  final _services=<String,List<fbp.BluetoothService>>{};
  final _notifications=<String,StreamSubscription<List<int>>>{};
  final _owned=<String>{};
  StreamSubscription<dynamic>? _scanSub,_connectionSub;
  bool _scanning=false,_closed=false;
  bool get _windows=>Platform.isWindows;
  String _id(String value)=>deviceId(value,windows:_windows);
  fbp.BluetoothDevice _device(String id)=>_devices.putIfAbsent(id,()=>fbp.BluetoothDevice.fromId(id));
  void initialize(){
    if(_windows){
      UniversalBle.onScanResult=(d){
        if(!_closed&&_scanning)onFound(MudraDevice(id:_id(d.deviceId),name:d.name??'',rssi:d.rssi));
      };
    }else{
      _scanSub=fbp.FlutterBluePlus.onScanResults.listen((results){
        if(_closed||!_scanning)return;
        for(final result in results){
          final d=result.device,id=_id(d.remoteId.str);
          _devices[id]=d;
          final name=d.platformName.isNotEmpty?d.platformName:result.advertisementData.advName;
          onFound(MudraDevice(id:id,name:name,rssi:result.rssi));
        }
      });
    }
    _connectionSub=fbp.FlutterBluePlus.events.onConnectionStateChanged.listen((event){
      final id=_id(event.device.remoteId.str);
      _devices[id]=event.device;
      if(event.connectionState==fbp.BluetoothConnectionState.disconnected){
        _services.remove(id);
        unawaited(_clearNotifications(id));
        if(_owned.remove(id)&&!_closed)onDisconnected(id);
      }
    });
  }
  Future<void> checkAvailability() async {
    final state=await fbp.FlutterBluePlus.adapterState.first.timeout(const Duration(seconds:5));
    if(state!=fbp.BluetoothAdapterState.on)throw StateError(switch(state){
      fbp.BluetoothAdapterState.off=>'Bluetooth is turned off.',
      fbp.BluetoothAdapterState.unauthorized=>'Allow Bluetooth access in system settings.',
      fbp.BluetoothAdapterState.unavailable=>'Bluetooth is not available on this computer.',
      _=>'Bluetooth is not ready. Try again.'
    });
  }
  Future<void> systemDevices() async {
    if(_windows){
      final results=await UniversalBle.getSystemDevices(withServices:const <String>[]).timeout(const Duration(seconds:10));
      for(final d in results){
        if(_closed)return;
        onFound(MudraDevice(id:_id(d.deviceId),name:d.name??'',system:true));
      }
    }else{
      // CoreBluetooth requires a service UUID to retrieve OS-connected devices.
      const service=String.fromEnvironment('MUDRA_DISCOVERY_SERVICE',defaultValue:'fff0');
      final byId=<String,fbp.BluetoothDevice>{for(final d in fbp.FlutterBluePlus.connectedDevices)_id(d.remoteId.str):d};
      for(final d in await fbp.FlutterBluePlus.systemDevices([fbp.Guid(service)]).timeout(const Duration(seconds:10))){
        byId[_id(d.remoteId.str)]=d;
      }
      for(final entry in byId.entries){
        if(_closed)return;
        _devices[entry.key]=entry.value;
        onFound(MudraDevice(id:entry.key,name:entry.value.platformName,system:true));
      }
    }
  }
  Future<void> startScan() async {
    if(_closed)return;
    _scanning=true;
    if(_windows){await UniversalBle.startScan();}
    else{await fbp.FlutterBluePlus.startScan(timeout:const Duration(seconds:10));}
  }
  Future<void> stopScan() async {
    _scanning=false;
    if(_windows){await UniversalBle.stopScan();}
    else{await fbp.FlutterBluePlus.stopScan();}
  }
  Future<void> connect(String id) async {
    final d=_device(id);
    _services.remove(id);
    if(!d.isConnected){
      await d.connect(autoConnect:false,mtu:247,timeout:const Duration(seconds:35),license:fbp.License.free);
    }
    // Windows HID-connected devices need time for GATT to settle.
    await Future<void>.delayed(Duration(milliseconds:_windows?1000:450));
    if(_closed||!d.isConnected)throw StateError('Device disconnected during connection');
    _owned.add(id);
  }
  Future<List<fbp.BluetoothService>> _discover(String id,{bool refresh=false}) async {
    if(refresh||!_services.containsKey(id)){
      _services[id]=await _device(id).discoverServices();
    }
    return _services[id]!;
  }
  List<String> _properties(fbp.CharacteristicProperties p)=>[
    if(p.read)'read',if(p.write)'write',if(p.writeWithoutResponse)'writeWithoutResponse',
    if(p.notify)'notify',if(p.indicate)'indicate',
  ];
  Future<List<Map<String,dynamic>>> discover(String id) async => [
    for(final s in await _discover(id,refresh:true)){
      'uuid':s.uuid.toString(),'characteristics':[
        for(final c in s.characteristics){'uuid':c.uuid.toString(),'properties':_properties(c.properties)}
      ]
    }
  ];
  Future<fbp.BluetoothCharacteristic> _characteristic(String id,String service,String characteristic) async {
    fbp.BluetoothCharacteristic? find(List<fbp.BluetoothService> services){
      for(final s in services){
        if(normalizeUuid(s.uuid.toString())!=normalizeUuid(service))continue;
        for(final c in s.characteristics){
          if(normalizeUuid(c.uuid.toString())==normalizeUuid(characteristic))return c;
        }
      }
      return null;
    }
    final c=find(await _discover(id))??find(await _discover(id,refresh:true));
    if(c==null)throw StateError('Characteristic not found');
    return c;
  }
  Future<Uint8List> read(String id,String service,String characteristic) async =>
    Uint8List.fromList(await (await _characteristic(id,service,characteristic)).read());
  Future<void> write(String id,String service,String characteristic,Uint8List value,{required bool withoutResponse}) async {
    await (await _characteristic(id,service,characteristic)).write(value,withoutResponse:withoutResponse);
    if(_windows)await Future<void>.delayed(const Duration(milliseconds:150));
  }
  String _key(String id,String service,String characteristic)=>'$id|${normalizeUuid(service)}|${normalizeUuid(characteristic)}';
  Future<void> subscribe(String id,String service,String characteristic) async {
    final key=_key(id,service,characteristic);
    if(_notifications.containsKey(key))return;
    final c=await _characteristic(id,service,characteristic);
    final sub=c.onValueReceived.listen((value){
      if(!_closed&&_owned.contains(id))onValue(id,service,characteristic,Uint8List.fromList(value),null);
    });
    _notifications[key]=sub;
    try{await c.setNotifyValue(true);}
    catch(_){_notifications.remove(key);await sub.cancel();rethrow;}
  }
  Future<void> unsubscribe(String id,String service,String characteristic) async {
    final key=_key(id,service,characteristic);
    try{await (await _characteristic(id,service,characteristic)).setNotifyValue(false);}
    finally{await _notifications.remove(key)?.cancel();}
  }
  Future<void> _clearNotifications(String id) async {
    for(final key in _notifications.keys.where((k)=>k.startsWith('$id|')).toList()){
      await _notifications.remove(key)?.cancel();
    }
  }
  Future<void> disconnect(String id) async {
    _owned.remove(id);_services.remove(id);
    await _clearNotifications(id);
    final d=_device(id);
    if(d.isConnected)await d.disconnect();
  }
  Future<void> dispose() async {
    _closed=true;
    try{await stopScan();}catch(_){}
    await _scanSub?.cancel();await _connectionSub?.cancel();
    for(final id in _owned.toList()){try{await disconnect(id);}catch(_){}}
    for(final s in _notifications.values.toList()){await s.cancel();}
    _notifications.clear();_services.clear();_devices.clear();
  }
}
