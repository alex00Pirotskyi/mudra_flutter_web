/// Discovery state is independent of the platform BLE plugin.
class MudraDevice {
  const MudraDevice({required this.id,required this.name,this.rssi,this.system=false});
  final String id,name;
  final int? rssi;
  final bool system;
}

String deviceId(String id,{required bool windows}) => windows?id.toUpperCase():id;
bool isMudraName(String? name) => (name??'').trim().toLowerCase().contains('mudra band');
String normalizeUuid(String uuid) {
  final s=uuid.toLowerCase().replaceAll('-','');
  final match=RegExp(r'^([0-9a-f]{8})00001000800000805f9b34fb$').firstMatch(s);
  final value=match?.group(1)??s;
  return value.length==8&&value.startsWith('0000')?value.substring(4):value;
}

class MudraDiscovery {
  final _devices=<String,MudraDevice>{};
  final _misses=<String,int>{};
  final _seen=<String>{};
  Iterable<MudraDevice> get devices {
    final result=_devices.values.toList();
    result.sort((a,b){
      if(a.system!=b.system)return a.system?-1:1;
      final signal=(b.rssi??-999).compareTo(a.rssi??-999);
      return signal!=0?signal:a.name.compareTo(b.name);
    });
    return result;
  }
  void begin(){_seen.clear();}
  void add(MudraDevice d){
    if(!isMudraName(d.name)||d.id.isEmpty)return;
    final previous=_devices[d.id];
    // Only merge system provenance from this scan window. Keep an advertising
    // RSSI instead of replacing it with a system enumeration placeholder.
    final system=d.system||(_seen.contains(d.id)&&previous?.system==true);
    _devices[d.id]=MudraDevice(id:d.id,name:d.name,rssi:d.rssi??previous?.rssi,system:system);
    _seen.add(d.id);_misses.remove(d.id);
  }
  void finish({Set<String> connected=const {}}){
    for(final id in _devices.keys.toList()){
      if(connected.contains(id)||_seen.contains(id))continue;
      final missed=(_misses[id]??0)+1;
      if(missed>=4){_devices.remove(id);_misses.remove(id);}else{_misses[id]=missed;}
    }
  }
}
