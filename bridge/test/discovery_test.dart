import 'package:flutter_test/flutter_test.dart';
import 'package:mudra_bridge/discovery.dart';
void main(){
  test('Mudra-only discovery is case insensitive',(){
    expect(isMudraName(' Mudra BAND 123 '),isTrue);
    expect(isMudraName('Mouse'),isFalse);
    expect(isMudraName(null),isFalse);
  });
  test('system and scanned copies merge; system devices need not advertise',(){
    final d=MudraDiscovery();d.begin();
    d.add(const MudraDevice(id:'A',name:'Mudra Band',system:true));
    d.add(const MudraDevice(id:'A',name:'Mudra Band',rssi:-62));
    d.add(const MudraDevice(id:'B',name:'Mudra Band B',system:true));
    d.add(const MudraDevice(id:'C',name:'Keyboard'));
    d.finish();
    expect(d.devices.length,2);
    expect(d.devices.first.id,'A');
    expect(d.devices.first.system,isTrue);
    expect(d.devices.first.rssi,-62);
    expect(d.devices.last.id,'B');
    expect(d.devices.last.rssi,isNull);
  });
  test('stale devices expire after four full windows, connected devices remain',(){
    final d=MudraDiscovery();d.begin();
    d.add(const MudraDevice(id:'A',name:'Mudra Band'));
    d.add(const MudraDevice(id:'B',name:'Mudra Band B'));
    d.finish();
    for(var i=0;i<3;i++){d.begin();d.finish(connected:{'A'});}
    expect(d.devices.length,2);
    d.begin();d.finish(connected:{'A'});
    expect(d.devices.single.id,'A');
  });
  test('canonical ID and UUID normalization',(){
    expect(deviceId('ab:cd',windows:true),'AB:CD');
    expect(deviceId('AbCd',windows:false),'AbCd');
    expect(normalizeUuid('0000FFFF-0000-1000-8000-00805F9B34FB'),'ffff');
    expect(normalizeUuid('FFFF'),'ffff');
    expect(normalizeUuid('12345678-0000-1000-8000-00805f9b34fb'),'12345678');
    expect(normalizeUuid('12345678-1111-2222-3333-123456789abc'),'12345678111122223333123456789abc');
  });
}
