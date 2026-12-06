export const MAX_COMMAND = 8192;
export const MAX_FRAME = 262144;
export const OPERATIONS = new Set(['discover', 'read', 'write', 'subscribe', 'unsubscribe']);
export const ID = /^[a-zA-Z0-9_-]{1,100}$/;
export const ACCOUNT = /^[0-9]{1,20}$/;
export const SECRET = /^[a-f0-9]{64}$/;
export const UUID = /^(?:[a-f0-9]{4}|[a-f0-9]{8}|[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/i;
export function parseCredential(value) {
  if (typeof value !== 'string') return null;
  const parts = value.split('.');
  if (parts.length !== 3 || !ACCOUNT.test(parts[0]) || !ID.test(parts[1]) || !SECRET.test(parts[2])) return null;
  return { uid: parts[0], id: parts[1], secret: parts[2] };
}
export function validateCommand(m) {
  if (!m || m.type !== 'command' || !ID.test(m.id ?? '') || !ID.test(m.gateway ?? '') ||
      !OPERATIONS.has(m.op) || typeof m.device !== 'string' || m.device.length < 1 || m.device.length > 150) return false;
  if (m.op !== 'discover' && (typeof m.service !== 'string' || typeof m.characteristic !== 'string' ||
      !UUID.test(m.service) || !UUID.test(m.characteristic))) return false;
  if (m.op === 'write' && (typeof m.hex !== 'string' || !/^(?:[0-9a-f]{2}){1,512}$/i.test(m.hex) || typeof m.withResponse !== 'boolean')) return false;
  return true;
}
export function allowedAccount(uid, allowlist) {
  return typeof uid === 'string' && ACCOUNT.test(uid) && String(allowlist || '').split(',').map(s => s.trim()).includes(uid);
}
export function validateState(devices) {
  return Array.isArray(devices) && devices.length <= 8 && devices.every(d => d && typeof d.id === 'string' &&
    d.id.length > 0 && d.id.length <= 150 && typeof d.name === 'string' && d.name.length <= 150 && typeof d.writable === 'boolean');
}
