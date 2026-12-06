import test from 'node:test';
import assert from 'node:assert/strict';
import {parseCredential,validateCommand,validateState,validateAvailable,canRouteCommand} from '../src/protocol.mjs';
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

test('remote discovery requires local opt-in and a currently advertised device',()=>{
  const state={remoteDiscovery:true,available:[{id:'nearby',name:'Mudra Band 1',system:true,rssi:null}],devices:[{id:'connected',name:'Mudra Band 2',writable:false}]};
  const cmd={type:'command',id:'a',gateway:'g',op:'scan'};
  assert.equal(validateAvailable(state.available),true);
  assert.equal(canRouteCommand(cmd,state),true);
  assert.equal(canRouteCommand({...cmd,op:'connect',device:'nearby'},state),true);
  assert.equal(canRouteCommand({...cmd,op:'connect',device:'unknown'},state),false);
  assert.equal(canRouteCommand({...cmd,op:'disconnect',device:'connected'},state),true);
  assert.equal(canRouteCommand({...cmd,op:'disconnect',device:'nearby'},state),false);
  assert.equal(canRouteCommand(cmd,{...state,remoteDiscovery:false}),false);
  assert.equal(canRouteCommand({...base,device:'connected'},state),false);
  assert.equal(canRouteCommand({...base,op:'read',device:'connected'},state),true);
  assert.equal(validateCommand({...cmd,device:'arbitrary'}),false);
  assert.equal(validateAvailable([{id:'x',name:'Mouse',system:false,rssi:-40}]),false);
  assert.equal(validateAvailable(Array(65).fill(state.available[0])),false);
});
