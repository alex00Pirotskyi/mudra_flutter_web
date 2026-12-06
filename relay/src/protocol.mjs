export const MAX_COMMAND = 8192;
export const MAX_FRAME = 262144;
export const OPERATIONS = new Set(['discover', 'read', 'write', 'subscribe', 'unsubscribe']);
export const DEVICE_OPERATIONS = new Set(['scan','connect','disconnect']);
export const ID = /^[a-zA-Z0-9_-]{1,100}$/;
export const ACCOUNT = /^[a-f0-9]{64}$/;
export const SECRET = /^[a-f0-9]{64}$/;
export const UUID = /^(?:[a-f0-9]{4}|[a-f0-9]{8}|[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/i;
export function parseCredential(value) {
  if (typeof value !== 'string') return null;
  const parts = value.split('.');
  if (parts.length !== 3 || !ACCOUNT.test(parts[0]) || !ID.test(parts[1]) || !SECRET.test(parts[2])) return null;
  return { uid: parts[0], id: parts[1], secret: parts[2] };
}
export function validateCommand(m) {
  if (!m || m.type !== 'command' || typeof m.id !== 'string' || !ID.test(m.id) || typeof m.gateway !== 'string' || !ID.test(m.gateway)) return false;
  if (m.op === 'scan') return m.device === undefined || m.device === null;
  if ((!OPERATIONS.has(m.op) && !DEVICE_OPERATIONS.has(m.op)) || typeof m.device !== 'string' || m.device.length < 1 || m.device.length > 150) return false;
  if (m.op === 'connect' || m.op === 'disconnect') return true;
  if (m.op !== 'discover' && (typeof m.service !== 'string' || typeof m.characteristic !== 'string' ||
      !UUID.test(m.service) || !UUID.test(m.characteristic))) return false;
  if (m.op === 'write' && (typeof m.hex !== 'string' || !/^(?:[0-9a-f]{2}){1,512}$/i.test(m.hex) || typeof m.withResponse !== 'boolean')) return false;
  return true;
}
export function validateState(devices) {
  return Array.isArray(devices) && devices.length <= 8 && devices.every(d => d && typeof d.id === 'string' &&
    d.id.length > 0 && d.id.length <= 150 && typeof d.name === 'string' && d.name.length <= 150 && typeof d.writable === 'boolean');
}

export function validateAvailable(devices) {
  return Array.isArray(devices) && devices.length <= 64 &&
    devices.every(d => d && typeof d.id === 'string' && d.id.length > 0 && d.id.length <= 150 &&
      typeof d.name === 'string' && d.name.length <= 150 && d.name.toLowerCase().includes('mudra band') &&
      typeof d.system === 'boolean' && (d.rssi === null || (Number.isInteger(d.rssi) && d.rssi >= -127 && d.rssi <= 20)));
}
export function canRouteCommand(m,state) {
  if(!validateCommand(m))return false;
  if(DEVICE_OPERATIONS.has(m.op)){
    if(state.remoteDiscovery!==true)return false;
    if(m.op==='scan')return true;
    if(m.op==='connect')return Array.isArray(state.available)&&state.available.some(d=>d.id===m.device);
    return Array.isArray(state.devices)&&state.devices.some(d=>d.id===m.device);
  }
  return Array.isArray(state.devices)&&state.devices.some(d=>d.id===m.device&&(m.op!=='write'||d.writable));
}
