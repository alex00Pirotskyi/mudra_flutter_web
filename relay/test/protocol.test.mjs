import test from 'node:test';
import assert from 'node:assert/strict';
import {parseCredential,validateCommand,validateState} from '../src/protocol.mjs';
const base={type:'command',id:'r1',gateway:'g1',device:'physical-device',op:'write',service:'180a',characteristic:'2a26',hex:'010203',withResponse:true};
test('credentials require exact account, id and random secret',()=>{
  assert.equal(parseCredential('b'.repeat(64)+'.bridge.'+'a'.repeat(64)).uid,'b'.repeat(64));
  for(const bad of ['', '12.bridge.123','abc.bridge.'+'a'.repeat(64),'b'.repeat(64)+'.a.b.'+'a'.repeat(64)])assert.equal(parseCredential(bad),null);
});
test('generic write validation',()=>{
  assert.equal(validateCommand(base),true);
  for(const change of [{op:'dfu'},{hex:'1'},{hex:'xx'},{hex:'aa'.repeat(513)},{withResponse:null},{service:'invalid'},{device:''},{id:'bad id'}])assert.equal(validateCommand({...base,...change}),false);
});
test('discovery and state validation',()=>{
  assert.equal(validateCommand({...base,op:'discover',service:null,characteristic:null}),true);
  assert.equal(validateState([{id:'x',name:'Band',writable:false}]),true);
  assert.equal(validateState([{id:'x',name:'Band'}]),false);
  assert.equal(validateState(Array(9).fill({id:'x',name:'Band',writable:true})),false);
});
