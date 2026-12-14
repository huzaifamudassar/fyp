import {
  AdminValidationError,
  createAdminService,
} from '../../functions/src/admin_service.js';

// HTTP adapter for the Admin Console (module M15) operations. The console's
// reads go straight to the Realtime Database from the app; every write is a
// POST to /v1/admin/<operation> here, where the caller's Firebase ID token is
// verified and the administrator role is re-checked against the database on
// every call. All business rules live in functions/src/admin_service.js —
// the same module the Firebase `admin*` callables wrap — so the AWS staging
// path and the Firebase path cannot drift apart.

export class AdminActionError extends Error {
  constructor(statusCode, code, message) {
    super(message);
    this.name = 'AdminActionError';
    this.statusCode = statusCode;
    this.code = code;
  }
}

function fail(statusCode, code, message) {
  throw new AdminActionError(statusCode, code, message);
}

function jsonResponse(statusCode, body) {
  return {
    statusCode,
    headers: {
      'content-type': 'application/json',
      'cache-control': 'no-store',
      'access-control-allow-origin': '*',
    },
    body: JSON.stringify(body),
  };
}

function bearerToken(headers = {}) {
  const authorization = Object.entries(headers)
    .find(([key]) => key.toLowerCase() === 'authorization')?.[1];
  const match = typeof authorization === 'string'
    ? /^Bearer\s+([^\s]+)$/i.exec(authorization.trim()) : null;
  if (!match) fail(401, 'unauthenticated', 'Authentication is required.');
  return match[1];
}

function parseBody(event) {
  if (typeof event?.body !== 'string') fail(400, 'invalid-argument', 'Request body is required.');
  try {
    const text = event.isBase64Encoded
      ? Buffer.from(event.body, 'base64').toString('utf8') : event.body;
    const body = JSON.parse(text);
    if (body === null || typeof body !== 'object' || Array.isArray(body)) {
      fail(400, 'invalid-argument', 'Request body must be a JSON object.');
    }
    return body;
  } catch (error) {
    if (error instanceof AdminActionError) throw error;
    fail(400, 'invalid-argument', 'Request body must be valid JSON.');
  }
}

function routeOf(event) {
  // Same routing convention as the alert-actions service: routeKey is the
  // matched route without the stage name; rawPath is the fallback.
  if (typeof event?.routeKey === 'string' && event.routeKey.includes(' /')) {
    return event.routeKey;
  }
  const method = event?.requestContext?.http?.method ?? event?.httpMethod ?? '';
  let path = event?.rawPath ?? event?.path ?? '';
  const stage = event?.requestContext?.stage;
  if (stage && stage !== '$default' && path.startsWith(`/${stage}/`)) {
    path = path.slice(stage.length + 1);
  }
  return `${method.toUpperCase()} ${path}`;
}

function statusForCode(code) {
  return {
    'invalid-argument': 400,
    unauthenticated: 401,
    'permission-denied': 403,
    'not-found': 404,
    'failed-precondition': 409,
    'already-exists': 409,
  }[code] ?? 500;
}

const ROUTES = Object.freeze({
  'POST /v1/admin/create-user': 'createUser',
  'POST /v1/admin/set-user-role': 'setUserRole',
  'POST /v1/admin/set-user-active': 'setUserActive',
  'POST /v1/admin/update-user-profile': 'updateUserProfile',
  'POST /v1/admin/update-user-assignments': 'updateUserAssignments',
  'POST /v1/admin/delete-user': 'deleteUser',
  'POST /v1/admin/register-helmet': 'registerHelmet',
  'POST /v1/admin/assign-helmet': 'assignHelmet',
  'POST /v1/admin/set-helmet-site': 'setHelmetSite',
  'POST /v1/admin/retire-helmet': 'retireHelmet',
  'POST /v1/admin/rotate-helmet-secret': 'rotateHelmetSecret',
  'POST /v1/admin/upsert-site': 'upsertSite',
  'POST /v1/admin/set-site-supervisors': 'setSiteSupervisors',
  'POST /v1/admin/set-helmet-thresholds': 'setHelmetThresholds',
});

async function authenticateAdministrator(event, auth, database) {
  let decoded;
  try {
    decoded = await auth.verifyIdToken(bearerToken(event?.headers), true);
  } catch (error) {
    if (error instanceof AdminActionError) throw error;
    fail(401, 'unauthenticated', 'The sign-in session is invalid or expired.');
  }
  const uid = decoded?.uid;
  if (typeof uid !== 'string' || uid.length === 0) {
    fail(401, 'unauthenticated', 'The sign-in session is invalid or expired.');
  }
  const user = (await database.ref(`users/${uid}`).get()).val();
  if (!user || user.active !== true) {
    fail(403, 'permission-denied', 'The account is disabled or unavailable.');
  }
  const effectiveRole = decoded.role ?? (user.role === 'worker' ? 'worker' : null);
  if (!effectiveRole || user.role !== effectiveRole || effectiveRole !== 'administrator') {
    fail(403, 'permission-denied', 'Trusted administrator authorization is missing.');
  }
  return { uid, user, role: effectiveRole };
}

export function createAdminActionsHandler({
  auth,
  database,
  now = () => Date.now(),
  service = null,
}) {
  const adminService = service ?? createAdminService({ database, auth, now });
  return async function handle(event) {
    try {
      const method = ROUTES[routeOf(event)];
      if (!method) fail(404, 'not-found', 'Route not found.');
      const actor = await authenticateAdministrator(event, auth, database);
      const body = parseBody(event);
      const result = await adminService[method]({ uid: actor.uid }, body);
      return jsonResponse(200, result ?? {});
    } catch (error) {
      if (error instanceof AdminActionError) {
        return jsonResponse(error.statusCode, { error: { code: error.code, message: error.message } });
      }
      if (error instanceof AdminValidationError) {
        return jsonResponse(statusForCode(error.code), {
          error: { code: error.code, message: error.message },
        });
      }
      return jsonResponse(500, {
        error: { code: 'internal', message: 'The admin operation could not be completed.' },
      });
    }
  };
}
