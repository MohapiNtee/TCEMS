import { test } from 'node:test';
import assert from 'node:assert/strict';
import { enforcePersistentAuthLimit, internalFilePath, recordSecurityAudit } from '../server/finalSecurity.ts';
import { assertBrowserSecretsAbsent, validateDeployment } from '../server/deploymentConfig.ts';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { Request, Response } from 'express';

const req = { ip: '127.0.0.1', socket: {} } as Request;
function response() {
  const state = { status: 200, headers: {} as Record<string,string> };
  const res = { setHeader(k:string,v:string) { state.headers[k]=v; }, status(n:number) { state.status=n; return this; }, json() {} } as unknown as Response;
  return { state, res };
}
function client(result: unknown, reject = false) {
  return { rpc(name: string, args: Record<string,string>) {
    assert.equal(name,'consume_auth_admission_phase7');
    assert.equal(args.p_scope,'recovery');
    assert.match(args.p_ip_hash,/^[a-f0-9]{64}$/);
    assert.match(args.p_subject_hash,/^[a-f0-9]{64}$/);
    return { abortSignal: async () => { if (reject) throw Error('network'); return result; } };
  } } as unknown as SupabaseClient;
}
test('persistent admission succeeds or returns 429 and retry-after', async () => {
  const {state,res}=response();
  assert.equal(await enforcePersistentAuthLimit(client({data:0,error:null}),req,res,'recovery','test@example.com'),true);
  assert.equal(await enforcePersistentAuthLimit(client({data:120,error:null}),req,res,'recovery','test@example.com'),false);
  assert.equal(state.status,429); assert.equal(state.headers['Retry-After'],'120');
});
test('admission fails closed when database is missing, rejects or returns invalid values', async () => {
  for (const c of [null,client({error:{code:'XX000'}}),client({},true),client({data:'0',error:null}),client({data:-1,error:null})]) {
    const {state,res}=response();
    assert.equal(await enforcePersistentAuthLimit(c,req,res,'recovery','test@example.com'),false);
    assert.equal(state.status,503);
  }
});
test('audit wrapper propagates database and network errors', async () => {
  await recordSecurityAudit('TEST',async()=>({error:null}));
  await assert.rejects(recordSecurityAudit('TEST',async()=>({error:{message:'private'}})),/SECURITY_AUDIT_UNAVAILABLE/);
  await assert.rejects(recordSecurityAudit('TEST',async()=>{throw Error('network')}),/SECURITY_AUDIT_UNAVAILABLE/);
});
test('internal paths denied including encoded variants, public routes allowed', () => {
  for (const p of ['/supabase/migrations/013.sql','/%73upabase/migrations/x','/SUPABASE/x','/server.ts','/.env.local','/%252eenv','/assets/a.js.map','/docs/readme.md','/package.json','/a/../server/x','/x%00','/a%5cserver%5cx','/x.SQL?raw']) assert.equal(internalFilePath(p),true,p);
  for (const p of ['/','/api/auth/me','/api/system/migration-sql','/src/assets/images/logo.png','/assets/index.js','/src/lib/supabase.ts']) assert.equal(internalFilePath(p),false,p);
});
const cfg={url:'https://project.supabase.co',anonKey:'sb_publishable_example',serviceRoleKey:'sb_secret_example'};
test('production requires safe origins, keys and local-only bind for localhost', () => {
  assert.equal(validateDeployment({APP_URL:'http://localhost:3000'},cfg,true),'127.0.0.1');
  assert.equal(validateDeployment({APP_URL:'https://tcems.example.com'},cfg,true),'0.0.0.0');
  assert.throws(()=>validateDeployment({APP_URL:'http://tcems.example.com'},cfg,true));
  assert.throws(()=>validateDeployment({APP_URL:'https://tcems.example.com'},{...cfg,serviceRoleKey:''},true));
  assert.throws(()=>validateDeployment({APP_URL:'https://tcems.example.com',VITE_SUPABASE_URL:'https://other.supabase.co'},cfg,true));
});
test('privileged key cannot be configured as a browser key', () => {
  const legacy = 'e30.'+Buffer.from(JSON.stringify({role:'service_role'})).toString('base64url')+'.x';
  assert.throws(()=>assertBrowserSecretsAbsent({VITE_SUPABASE_ANON_KEY:cfg.serviceRoleKey}));
  assert.throws(()=>assertBrowserSecretsAbsent({VITE_ANY:legacy}));
  assert.throws(()=>validateDeployment({}, {...cfg,anonKey:cfg.serviceRoleKey},false));
  assert.doesNotThrow(()=>assertBrowserSecretsAbsent({VITE_SUPABASE_ANON_KEY:cfg.anonKey}));
});
