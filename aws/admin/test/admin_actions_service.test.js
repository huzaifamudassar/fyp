import assert from 'node:assert/strict';
import test from 'node:test';

import { AdminValidationError } from '../../../functions/src/admin_service.js';
import { createAdminActionsHandler } from '../admin_actions_service.js';

const ADMIN_USER = { role: 'administrator', active: true };
const SUPERVISOR_USER = { role: 'supervisor', active: true };

function fakeDatabase(users) {
  return {
    ref(path) {
      return {
        async get() {
          const uid = path.startsWith('users/') ? path.slice('users/'.length) : null;
          const value = uid ? users[uid] ?? null : null;
          return { val: () => value };
        },
      };
    },
  };
}

function fakeAuth(claimsByToken) {
  return {
    async verifyIdToken(token) {
      const claims = claimsByToken[token];
      if (!claims) throw new Error('auth/argument-error');
      return claims;
    },
  };
}

function event(routeKey, token, body = {}) {
  return {
    routeKey,
    headers: token ? { authorization: `Bearer ${token}` } : {},
    body: JSON.stringify(body),
  };
}

function handlerWith(service, users = { 'admin-1': ADMIN_USER }) {
  return createAdminActionsHandler({
    auth: fakeAuth({
      'admin-token': { uid: 'admin-1', role: 'administrator' },
      'supervisor-token': { uid: 'sup-1', role: 'supervisor' },
    }),
    database: fakeDatabase({ 'sup-1': SUPERVISOR_USER, ...users }),
    service,
  });
}

test('requests without a bearer token are unauthenticated', async () => {
  const handler = handlerWith({});
  const response = await handler(event('POST /v1/admin/set-user-active', null, {}));
  assert.equal(response.statusCode, 401);
  assert.equal(JSON.parse(response.body).error.code, 'unauthenticated');
});

test('non-administrators are rejected even with a valid token', async () => {
  const handler = handlerWith({});
  const response = await handler(
    event('POST /v1/admin/set-user-active', 'supervisor-token', { uid: 'x', active: false }),
  );
  assert.equal(response.statusCode, 403);
  assert.equal(JSON.parse(response.body).error.code, 'permission-denied');
});

test('unknown admin routes return 404', async () => {
  const handler = handlerWith({});
  const response = await handler(event('POST /v1/admin/nuke-everything', 'admin-token', {}));
  assert.equal(response.statusCode, 404);
});

test('administrator calls dispatch to the admin service with the actor uid', async () => {
  const calls = [];
  const handler = handlerWith({
    async setUserActive(actor, input) {
      calls.push([actor, input]);
      return { user: { uid: input.uid, active: input.active } };
    },
  });
  const response = await handler(
    event('POST /v1/admin/set-user-active', 'admin-token', { uid: 'worker-9', active: false }),
  );
  assert.equal(response.statusCode, 200);
  assert.deepEqual(JSON.parse(response.body), { user: { uid: 'worker-9', active: false } });
  assert.deepEqual(calls, [[{ uid: 'admin-1' }, { uid: 'worker-9', active: false }]]);
});

test('service validation errors keep their code and message', async () => {
  const handler = handlerWith({
    async deleteUser() {
      throw new AdminValidationError('User not found.', 'not-found');
    },
  });
  const response = await handler(
    event('POST /v1/admin/delete-user', 'admin-token', { uid: 'missing' }),
  );
  assert.equal(response.statusCode, 404);
  const body = JSON.parse(response.body);
  assert.equal(body.error.code, 'not-found');
  assert.equal(body.error.message, 'User not found.');
});
