import { randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';
import { ApiError } from '../validation.mjs';
import { createIdentitySessionLimiter } from '../identity_session_limiter.mjs';

export function hashAdminPassword(password) {
  if (
    typeof password !== 'string' ||
    password.length < 12 ||
    password.length > 128
  ) {
    throw new Error('Admin password must contain 12–128 characters');
  }
  const salt = randomBytes(16).toString('hex');
  return `scrypt:${salt}:${scryptSync(password, salt, 32).toString('hex')}`;
}

export function createAdminAuth({ username, passwordHash, now = Date.now }) {
  if (
    !/^[A-Za-z0-9_.@-]{3,64}$/.test(username ?? '') ||
    !/^scrypt:[a-f0-9]{32}:[a-f0-9]{64}$/.test(passwordHash ?? '')
  ) {
    throw new Error(
      'ADMIN_USERNAME and a valid ADMIN_PASSWORD_HASH are required',
    );
  }
  const [, salt, digest] = passwordHash.split(':');
  const expected = Buffer.from(digest, 'hex');
  const sessions = new Map();
  const limiter = createIdentitySessionLimiter({
    limit: 5,
    windowMs: 300_000,
    clock: now,
  });
  const fail = () =>
    new ApiError(401, 'admin_authentication', 'بيانات الدخول غير صحيحة.');
  function purge() {
    for (const [id, value] of sessions) {
      if (now() >= value.expiresAt || now() - value.lastSeen > 1_800_000)
        sessions.delete(id);
    }
  }
  return {
    login(input, peer) {
      const budget = limiter.check(peer);
      if (!budget.allowed)
        throw new ApiError(
          429,
          'rate_limited',
          'محاولات كثيرة. حاول بعد بضع دقائق.',
        );
      if (
        typeof input.password !== 'string' ||
        input.password.length > 128 ||
        typeof input.username !== 'string' ||
        input.username.length > 64
      )
        throw fail();
      const actual = scryptSync(input.password, salt, 32);
      if (!timingSafeEqual(actual, expected) || input.username !== username)
        throw fail();
      purge();
      if (sessions.size >= 32) sessions.delete(sessions.keys().next().value);
      const id = randomBytes(32).toString('base64url');
      const value = {
        id,
        username,
        csrf: randomBytes(32).toString('hex'),
        expiresAt: now() + 14_400_000,
        lastSeen: now(),
      };
      sessions.set(id, value);
      return value;
    },
    authenticate(cookie) {
      purge();
      const id =
        typeof cookie === 'string'
          ? cookie
              .split(';')
              .map((s) => s.trim())
              .find((s) => s.startsWith('maqwati_admin='))
              ?.slice(14)
          : null;
      const value = id && /^[\w-]{43}$/.test(id) ? sessions.get(id) : null;
      if (!value)
        throw new ApiError(
          401,
          'admin_session',
          'يرجى تسجيل الدخول إلى لوحة الإدارة.',
        );
      value.lastSeen = now();
      return value;
    },
    requireCsrf(session, token) {
      if (
        typeof token !== 'string' ||
        !/^[a-f0-9]{64}$/.test(token) ||
        !timingSafeEqual(Buffer.from(token), Buffer.from(session.csrf))
      ) {
        throw new ApiError(
          403,
          'csrf',
          'تعذر التحقق من الطلب. حدّث الصفحة وحاول مجددًا.',
        );
      }
    },
    logout(session) {
      sessions.delete(session.id);
    },
  };
}
