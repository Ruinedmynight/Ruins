'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { spawn } = require('node:child_process')
const { setTimeout: sleep } = require('node:timers/promises')
const { randomUUID } = require('node:crypto')
const net = require('node:net')

async function test() {
  const probe = net.createServer()
  await new Promise(resolve => probe.listen(0, '127.0.0.1', resolve))
  const port = probe.address().port
  await new Promise(resolve => probe.close(resolve))
  const folder = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'ruins-service-'))
  const nonce = randomUUID()
  fs.copyFileSync('Tests/service.cjs', path.join(folder, 'service.cjs'))
  fs.cpSync('Runtime/fetch/node_modules', path.join(folder, 'node_modules'), {recursive: true})
  const host = path.join(folder, 'IslandNode.cjs')
  fs.copyFileSync('Runtime/IslandNode.cjs', host)
  const child = spawn(process.execPath, [host, folder, String(port), nonce], {stdio: 'inherit'})
  async function waitFor(state) {
    for (let i = 0; i < 100; i++) {
      const status = path.join(folder, 'state')
      const value = fs.existsSync(status) ? fs.readFileSync(status, 'utf8') : ''
      if (value === nonce + ' ' + state) return
      if (child.exitCode !== null || value.includes('failed')) throw Error('Service stopped ' + value)
      await sleep(100)
    }
    throw Error('Timeout waiting for ' + state)
  }
  try {
    await waitFor('ready')
    const base = 'http://127.0.0.1:' + port
    const headers = {'X-Ruins-Session': nonce}
    for (const route of ['/config', '/ruins/status']) {
      assert.equal((await fetch(base + route)).status, 403)
    }
    const panel = base + '/website'
    assert.equal((await fetch(panel)).status, 403)
    const page = await fetch(panel, {headers})
    assert.deepEqual(await page.json(), {ok:true,forwarded:false})
    const cookie = page.headers.get('set-cookie').split(';')[0]
    const session = await fetch(panel + '/api/session', {headers:{cookie,origin:base}})
    assert.equal(session.status, 200)
    assert.equal((await fetch(panel + '/api/session', {headers:{cookie,origin:'https://example.org'}})).status,403)
    assert.equal((await fetch(base + '/config', {headers:{cookie}})).status, 403)
    console.log('PASS: in-source panel session and origin isolation')
    const config = await (await fetch(base + '/config', {headers})).json()
    const api = config.video.sites[0].api
    assert.equal(api, '/spider/mock/3')
    const response = await fetch(base + api + '/search', {headers, method: 'POST'})
    assert.match(await response.text(), /Island/)
    const status = await (await fetch(base + '/ruins/status', {headers})).json()
    assert.equal(status.configured, 1)
    fs.writeFileSync(path.join(folder, 'stop'), '')
    await waitFor('stopped')
    console.log('PASS: Ruins loopback session, config, search, status and shutdown')
  } finally {
    if (child.exitCode === null) child.kill()
    fs.rmSync(folder, {recursive: true, force: true})
  }
}
test().catch(error => { console.error(error); process.exitCode = 1 })
