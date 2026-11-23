import test from 'node:test';
import assert from 'node:assert/strict';
import { unitIdentityKey } from '../_shared/unit-identity.ts';
test('initial å does not change word/expression identity or original spelling', () => {
 const shown = 'å være glad i';
 assert.equal(unitIdentityKey(shown), unitIdentityKey('være glad i'));
 assert.equal(shown, 'å være glad i');
 assert.equal(unitIdentityKey('å gripe'), unitIdentityKey('gripe'));
 assert.equal(unitIdentityKey(' Å   være glad i '), 'være glad i');
});
test('internal å and different expression meanings stay distinct', () => {
 assert.equal(unitIdentityKey('ha lyst til å gå'), 'ha lyst til å gå');
 assert.notEqual(unitIdentityKey('være glad i'), unitIdentityKey('være glad til'));
 assert.equal(unitIdentityKey('å'), 'å');
});
