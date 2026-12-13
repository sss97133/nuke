// Offline executable contract only. All identities, enrollment, money and media are synthetic.
// Never connect to a configured service. This process starts its own local UNIX-socket cluster.
import assert from 'node:assert/strict'
import { createHash, createPublicKey, randomBytes, randomUUID, verify } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import pg from 'pg'

const dir = fileURLToPath(new URL('.', import.meta.url))
const tmp = mkdtempSync('/tmp/nuke-proof-')
const cluster = join(tmp, 'data')
const signer = join(tmp, 'replay')
const exec = (file, args, input) => execFileSync(file, args, {
  cwd: dir, input, env: { PATH: process.env.PATH, HOME: process.env.HOME, LANG: 'C' }, encoding: 'utf8'
})
const pgBin = name => join(process.env.PG_BINDIR ?? '/opt/homebrew/opt/postgresql@17/bin', name)
const sha = bytes => createHash('sha256').update(bytes).digest('hex')
const hex = () => randomBytes(32).toString('hex')
const simulator = process.env.PROOF_SIMULATOR
const now = () => Math.floor(Date.now() / 1000)
const files = ['before.jpg', 'during.mp4', 'after.jpg'].map(f => join(tmp, f))
const other = join(tmp, 'short.mp4')

// Locally generated test patterns only. Never read a photo library or fetch media.
function generate(file, color, seconds) {
  const format = seconds ? ['-t', String(seconds), '-c:v', 'mpeg4'] : ['-frames:v', '1']
  exec('ffmpeg', ['-loglevel', 'error', '-f', 'lavfi', '-i', 'color=' + color + ':s=256x144:r=10',
    ...format, '-threads', '1', file])
}

function manifest(paths) {
  const roles = ['before photo', 'during clip', 'after photo']
  assert.equal(paths.length, roles.length)
  const hashes = paths.map((file, i) => {
    const probe = JSON.parse(exec('ffprobe', ['-v', 'error', '-show_entries',
      'stream=codec_name,codec_type,duration,nb_frames', '-of', 'json', file]))
    assert.equal(probe.streams.length, 1)
    const s = probe.streams[0]
    assert.equal(s.codec_type, 'video')
    // Exact fixture formats only. Full production media validation is out of scope.
    if (i === 1) {
      assert.equal(s.codec_name, 'mpeg4')
      assert(Number(s.duration) > 0 && Number(s.nb_frames) > 1)
    } else assert.equal(s.codec_name, 'mjpeg')
    return sha(readFileSync(file))
  })
  assert.equal(new Set(hashes).size, 3)
  return sha(roles.map((role, i) => role + ':' + hashes[i]).join('\n'))
}
const terms = {
  job: randomUUID(), vehicle: randomUUID(), operation: randomUUID(), assignment: randomUUID(),
  payee: randomUUID(), termsHash: sha('synthetic K10 quote v2'), evidenceHash: null,
  amountMinor: 30000, currency: 'USD', starts: now() - 3600, ends: now()
}

// Fixed-order ASCII protocol for this test domain. No JSON serialization is signed.
// Only the server-issued, stored challenge is reconstructed by the verifier.
function message(c) {
  return Buffer.from(['nuke.test.delivery.v1', c.purpose, c.signer, c.enrollment, c.job, c.vehicle,
    c.operation, c.assignment, c.payee, c.termsHash, c.evidenceHash, c.nonce, c.amountMinor,
    c.currency, c.starts, c.ends, c.issued, c.expires].join('\n'), 'utf8')
}

function signTest(challenge, paths) {
  return JSON.parse(simulator
    ? exec('xcrun', ['simctl', 'spawn', simulator, signer, ...paths], JSON.stringify(challenge))
    : exec(signer, paths, JSON.stringify(challenge)))
}

function fixture(purpose) {
  const issued = now()
  const challenge = {
    purpose, signer: randomUUID(), enrollment: randomUUID(), ...terms,
    nonce: hex(), issued, expires: issued + 90
  }
  // Stand in for a separately registered key. No runtime registration protocol here.
  const generated = signTest(challenge, files)
  const key = createPublicKey({ format: 'der', type: 'spki', key: Buffer.from(generated.pub, 'base64') })
  return { challenge, signature: Buffer.from(generated.signature, 'base64'), key }
}

// The only caller inputs are the authenticated session principal and a signature.
// The issuer owns the challenge, role, enrollment and key. Even two successful
// verifications must contend on the same ledger row at submission time.
async function submit(pool, trusted, session, signature) {
  const { challenge: c, key } = trusted
  if (session !== c.signer || !key || key.asymmetricKeyType !== 'ec' ||
      key.asymmetricKeyDetails?.namedCurve !== 'prime256v1' ||
      !verify('sha256', message(c), key, signature)) return false
  const result = await pool.query(`
    UPDATE test_clock SET consumed = true
    WHERE operation = $1 AND purpose = $2 AND enrolled = true AND principal = $3
      AND fingerprint = $4 AND nonce = $5 AND current_review = $6
      AND ready IS TRUE AND disputed IS FALSE AND consumed IS FALSE
      AND issued <= clock_timestamp() AND expires > clock_timestamp()
      AND expires - issued <= interval '90 seconds'
    RETURNING purpose`, [c.operation, c.purpose, session, sha(key.export({ type: 'spki', format: 'der' })),
      c.nonce, sha(message(c))])
  return result.rowCount === 1
}

async function replay(pool) {
  generate(files[0], 'red')
  generate(files[1], 'black', 2)
  generate(files[2], 'blue')
  generate(other, 'black', 1)
  terms.evidenceHash = manifest(files)
  assert.throws(() => manifest([files[0], files[2], files[1]]))
  assert.throws(() => manifest([files[0], files[1], files[0]]))
  const provider = fixture('fileEvidence'), customer = fixture('acceptDelivery')
  const c = provider.challenge
  const shortened = [files[0], other, files[2]]
  for (const bad of [shortened, [files[2], files[1], files[0]], [files[0], files[1], files[0]]]) {
    assert.deepEqual(signTest(c, bad), { refused: true })
  }
  console.log('PASS original file hashes agree, swapped photos, duplicate image and shortened clip refused')
  assert.notEqual(c.signer, customer.challenge.signer)
  assert.notEqual(c.nonce, customer.challenge.nonce)
  assert.equal(c.evidenceHash, customer.challenge.evidenceHash)
  for (const proof of [provider, customer]) {
    const { challenge, key, signature } = proof
    assert(verify('sha256', message(challenge), key, signature))
    assert(!verify('sha256', message(challenge), key, Buffer.alloc(0)))
  }
  const mutations = {
    purpose: 'acceptDelivery', signer: customer.challenge.signer, enrollment: randomUUID(),
    job: randomUUID(), vehicle: randomUUID(), operation: randomUUID(), assignment: randomUUID(),
    payee: randomUUID(), termsHash: sha('new quote'), nonce: hex(), amountMinor: 30001, currency: 'EUR',
    evidenceHash: manifest(shortened),
    starts: c.starts - 1, ends: c.ends + 1, issued: c.issued - 1, expires: c.expires + 1
  }
  assert.deepEqual(Object.keys(c).sort(), Object.keys(mutations).sort())
  for (const [field, value] of Object.entries(mutations)) {
    assert(!verify('sha256', message({ ...c, [field]: value }), provider.key, provider.signature), field)
  }
  console.log('PASS Swift signatures verified independently for two purposes and two keys')
  console.log('PASS empty proof and all', Object.keys(mutations).length, 'single-field substitutions rejected')

  // One row per operation and role, including across issuance of fresh nonces.
  // Synthetic authoritative state. No payout endpoint or disbursement table exists.
  await pool.query(`CREATE TABLE test_clock (
    operation uuid NOT NULL, purpose text NOT NULL, principal uuid NOT NULL, fingerprint text NOT NULL,
    nonce text UNIQUE NOT NULL, current_review text NOT NULL, issued timestamptz NOT NULL,
    expires timestamptz NOT NULL, ready boolean NOT NULL, disputed boolean NOT NULL DEFAULT false,
    enrolled boolean NOT NULL DEFAULT true, consumed boolean NOT NULL DEFAULT false,
    PRIMARY KEY (operation,purpose))`)
  for (const { challenge: d, key } of [provider, customer]) {
    await pool.query(`INSERT INTO test_clock
      (operation,purpose,principal,fingerprint,nonce,current_review,issued,expires,ready)
      VALUES ($1,$2,$3,$4,$5,$6,to_timestamp($7),to_timestamp($8),$9)`,
    [d.operation, d.purpose, d.signer, sha(key.export({ type: 'spki', format: 'der' })),
      d.nonce, sha(message(d)), d.issued, d.expires, d.purpose === 'fileEvidence'])
  }
  const file = () => submit(pool, provider, c.signer, provider.signature)
  const accept = () => submit(pool, customer, customer.challenge.signer, customer.signature)
  assert.equal(await accept(), false, 'customer cannot sign off before evidence')
  assert.equal(await submit(pool, provider, customer.challenge.signer, provider.signature), false)
  assert.equal(await submit(pool, provider, c.signer, customer.signature), false)
  assert.equal(await submit(pool, { ...provider, key: customer.key }, c.signer, provider.signature), false)
  for (const [field, changed, original] of [
    ['enrolled', false, true], ['disputed', true, false], ['ready', false, true],
    ['current_review', hex(), sha(message(c))], ['nonce', hex(), c.nonce],
    ['fingerprint', hex(), sha(provider.key.export({ type: 'spki', format: 'der' }))],
    ['expires', new Date(c.issued * 1000), new Date(c.expires * 1000)],
    ['issued', new Date((c.issued + 60) * 1000), new Date(c.issued * 1000)]
  ]) {
    const set = value => pool.query("UPDATE test_clock SET " + field + "=$1 WHERE purpose='fileEvidence'", [value])
    await set(changed)
    assert.equal(await file(), false, field)
    await set(original)
  }
  console.log('PASS wrong user, swapped keys, revocation, dispute, readiness, stale scope, nonce and time controls')
  const tries = await Promise.all(Array.from({ length: 12 }, file))
  assert.equal(tries.filter(Boolean).length, 1)
  assert.equal(await file(), false)
  // Simulated independent evidence validation, deliberately separate from a valid signature.
  assert.equal(await accept(), false)
  await pool.query("UPDATE test_clock SET ready=true WHERE purpose='acceptDelivery'")
  assert.equal(await accept(), true)
  assert.equal(await accept(), false)
  console.log('PASS 1 of 12 concurrent submissions consumed the challenge, subsequent replay rejected')
  console.log('PASS independent simulated review and customer signature, no payment action')
}

let running = false, pool
try {
  assert.equal(process.platform, 'darwin')
  exec('xcrun', ['--sdk', 'iphoneos', 'swiftc', '-swift-version', '6', '-target', 'arm64-apple-ios17.0',
    '-typecheck', 'DeliverySignature.swift'])
  console.log('PASS iPhone Secure Enclave path typechecked only')
  const target = simulator ? ['--sdk', 'iphonesimulator', 'swiftc', '-target', 'arm64-apple-ios17.0-simulator'] : ['swiftc']
  exec('xcrun', [...target, '-swift-version', '6', 'DeliverySignature.swift', 'Replay.swift', '-o', signer])
  console.log('Ephemeral signing runtime', simulator ? 'iOS Simulator' : 'macOS')
  exec(pgBin('initdb'), ['-D', cluster, '-U', 'postgres', '--auth-local=trust', '--auth-host=reject', '--no-locale'])
  exec(pgBin('pg_ctl'), ['-D', cluster, '-l', join(tmp, 'pg.log'), '-o', "-h '' -k " + tmp, '-w', 'start'])
  running = true
  pool = new pg.Pool({ host: tmp, port: 5432, database: 'postgres', user: 'postgres', ssl: false, max: 12 })
  await replay(pool)
} finally {
  if (pool) await pool.end()
  if (running) exec(pgBin('pg_ctl'), ['-D', cluster, '-m', 'fast', '-w', 'stop'])
  rmSync(tmp, { recursive: true, force: false })
}
