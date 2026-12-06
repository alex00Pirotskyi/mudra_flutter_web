import test from 'node:test';
import assert from 'node:assert/strict';
import {accountIdsForEmails,validAccountIds} from '../../scripts/private-ui-accounts.mjs';
import {accountId} from '../src/password-auth.mjs';
test('deployment stores exactly the approved normalized account IDs',()=>{
  const ids=accountIdsForEmails(' A@Example.com, b@example.com, a@example.com ');
  assert.equal(ids,[accountId('a@example.com'),accountId('b@example.com')].join(','));
  assert.equal(validAccountIds(ids),true);
  assert.equal(validAccountIds('none'),false);
  assert.equal(validAccountIds('a@example.com'),false);
  assert.throws(()=>accountIdsForEmails(''));
  assert.throws(()=>accountIdsForEmails('not-an-email'));
});
