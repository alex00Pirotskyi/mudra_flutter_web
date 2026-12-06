import { createRemoteJWKSet, jwtVerify } from 'jose';

export function accessConfig(team, audience) {
  const issuer = String(team || '').trim().replace(/\/$/, '');
  const aud = String(audience || '').trim();
  if (!/^https:\/\/[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.cloudflareaccess\.com$/i.test(issuer) || !/^[a-f0-9]{64}$/i.test(aud)) {
    throw new Error('Configure Cloudflare Access team domain and application AUD tag');
  }
  return { issuer: issuer.toLowerCase(), audience: aud };
}

let cachedIssuer, cachedKeys;
export async function verifyAccessToken(token, config, keys) {
  if (typeof token !== 'string' || token.length > 16384 || !token) throw new Error('Missing or invalid access assertion');
  if (!keys) {
    if (cachedIssuer !== config.issuer) {
      cachedIssuer = config.issuer;
      cachedKeys = createRemoteJWKSet(new URL(config.issuer + '/cdn-cgi/access/certs'), {
        timeoutDuration: 5000, cooldownDuration: 30000, cacheMaxAge: 600000
      });
    }
    keys = cachedKeys;
  }
  const { payload } = await jwtVerify(token, keys, {
    issuer: config.issuer, audience: config.audience,
    algorithms: ['RS256'], requiredClaims: ['sub', 'exp', 'iat', 'iss', 'aud'],
    clockTolerance: 5
  });
  if (typeof payload.sub !== 'string' || !payload.sub || payload.sub.length > 256 ||
      typeof payload.email !== 'string' || payload.email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(payload.email) ||
      payload.type !== 'app' || payload.exp * 1000 <= Date.now()) {
    throw new Error('Assertion does not identify an active email user');
  }
  return { subject: payload.sub, email: payload.email, expires: payload.exp * 1000 };
}
