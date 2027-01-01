// Forged and expired access tokens against the real `getClaims`, with signing
// keys made here. No network. It needs the library outside the repository:
//
//   npm install --no-save --prefix /tmp/authjs @supabase/auth-js@2.121.0
//   AUTH_JS=/tmp/authjs node --test supabase/tests/minutes-tokens.test.ts

import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { join } from "node:path";
import { test } from "node:test";
import { callerFromToken } from "../functions/minutes/handler.ts";

assert.ok(process.env.AUTH_JS, "Set AUTH_JS to where @supabase/auth-js is installed (see this file).");
const { GoTrueClient } = createRequire(join(process.env.AUTH_JS, "package.json"))("@supabase/auth-js");

const userID = "11111111-2222-3333-4444-555555555555";
const algorithm = { name: "ECDSA", namedCurve: "P-256" };
const project = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
const attacker = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
const publicKey = { ...await crypto.subtle.exportKey("jwk", project.publicKey), kid: "key-1", alg: "ES256" };

const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
const later = () => Math.floor(Date.now() / 1000) + 3600;

async function token(claims: Record<string, unknown> = {}, key = project.privateKey, header: object = {}) {
  const signed = `${encode({ alg: "ES256", kid: "key-1", typ: "JWT", ...header })}.${
    encode({ sub: userID, role: "authenticated", exp: later(), ...claims })
  }`;
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, Buffer.from(signed));
  return `${signed}.${Buffer.from(signature).toString("base64url")}`;
}

// The Auth server: publishes the key, and refuses any token asked about.
const requests: string[] = [];
const client = new GoTrueClient({
  url: "https://auth.invalid",
  persistSession: false,
  autoRefreshToken: false,
  fetch: (url: string) => {
    requests.push(new URL(url).pathname);
    return Promise.resolve(
      url.endsWith("/jwks.json")
        ? Response.json({ keys: [publicKey] })
        : Response.json({ code: "bad_jwt", msg: "invalid JWT" }, { status: 403 }),
    );
  },
});
const identify = (jwt: string) => callerFromToken(jwt, (value) => client.getClaims(value));

test("accepts a good token, checking it here", async () => {
  assert.deepEqual(await identify(await token()), { kind: "user", id: userID });
  assert.deepEqual(await identify(await token()), { kind: "user", id: userID });
  assert.deepEqual(requests, ["/.well-known/jwks.json"]);
});

test("rejects expired and forged tokens", async () => {
  const good = await token();
  const [header, , signature] = good.split(".");
  const cases = {
    expired: await token({ exp: Math.floor(Date.now() / 1000) - 10 }),
    "no expiry": await token({ exp: undefined }),
    "signed with another key": await token({}, attacker.privateKey),
    "claims changed": `${header}.${encode({ sub: userID, role: "authenticated", exp: later() + 1 })}.${signature}`,
    unsigned: `${encode({ alg: "none" })}.${encode({ sub: userID, role: "authenticated", exp: later() })}.AAAA`,
    "shared secret": await token({}, project.privateKey, { alg: "HS256" }),
    "unknown key": await token({}, attacker.privateKey, { kid: "key-2" }),
    anonymous: await token({ is_anonymous: true }),
    "not a token": "sb_publishable_example",
  };
  for (const [name, jwt] of Object.entries(cases)) {
    assert.deepEqual(await identify(jwt), { kind: "rejected" }, name);
  }
});
