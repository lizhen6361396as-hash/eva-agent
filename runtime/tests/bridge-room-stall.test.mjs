// Regression tests for Hive room stalls: DSH peer tool equipping without external agents,
// early turn/end cleanup, @mention wake on leader closing replies, and `for` task recovery.
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';
import { Peers } from '../bridge/dsh-go-bridge/lib/agents/peers.js';
import { Rooms } from '../bridge/dsh-go-bridge/lib/agents/rooms.js';
import { Node } from '../bridge/dsh-go-bridge/lib/hive/node.js';

const tick = (ms = 25) => new Promise(resolve => setTimeout(resolve, ms));

test('dsh-peer equips peers tools on open/deliver even when wanted() is false', async () => {
  const live = new Map(), equipped = [];
  let created = 0;
  const ctx = {
    on: () => () => {},
    get(name) {
      if (name === 'agents') return { get: id => live.get(id), list: () => [...live.values()] };
      if (name === 'sessionController') return {
        create: async () => {
          const sessionId = `s${++created}`;
          live.set(sessionId, {
            id: sessionId,
            status: 'idle',
            session: { id: sessionId, header: { cwd: '/phone', origin: 'user' }, snapshotEvents: () => [] },
            ctx: { plugin(p) { equipped.push({ sessionId, name: p.name }); } },
          });
          return { sessionId };
        },
        resolveAgent: async id => ({ agent: live.get(id) }),
        prompt: async () => {},
      };
      return undefined;
    },
  };
  const { driver } = mountDshPeer(ctx, { getPeers: () => undefined, wanted: () => false });
  const key = await driver.open('dsh', '/phone');
  assert.equal(key, 'dsh/s1');
  assert.deepEqual(equipped, [{ sessionId: 's1', name: 'dsh-go-peers' }]);
});

test('peers.ended cleans up party.next when turn/end fires before turn/start', async () => {
  const delivered = [];
  let idle = true;
  const driver = {
    owns: key => key.startsWith('dsh/'),
    agents: async () => [{ id: 'dsh', label: 'DSH' }],
    sessions: () => [{ key: 'dsh/1', agent: 'dsh', label: 'DSH', cwd: '/w', busy: !idle }],
    describe: key => (key === 'dsh/1' ? { key, agent: 'dsh', label: 'DSH', cwd: '/w', busy: !idle } : undefined),
    idle: () => idle,
    open: async () => 'dsh/1',
    deliver: async (key, id, text) => {
      delivered.push({ id, text });
      idle = false;
      peers.took(key, id);
      return { accepted: true };
    },
    stop: async () => {},
  };
  const endedEvents = [];
  const peers = new Peers([driver], { logger: { warn() {} } });
  peers.rooms = {
    ended: (key, info) => endedEvents.push({ key, ...info }),
    look() {},
    rested() {},
    delivered() {},
  };

  peers.wake('dsh/1', { text: 'first turn', ctx: { spent: 0, limit: 20 }, room: 'r1', reply: true });
  await tick();
  assert.equal(delivered.length, 1);

  // Turn fails before turn/start ever fires (still in party.next).
  idle = true;
  peers.ended('dsh/1', 'failed', 'upstream 503');
  assert.equal(endedEvents.length, 1);
  assert.equal(endedEvents[0].outcome, 'failed');
  assert.equal(endedEvents[0].why, 'upstream 503');

  // Seat is not bricked: subsequent wake is delivered normally.
  peers.wake('dsh/1', { text: 'second turn', ctx: { spent: 0, limit: 20 }, room: 'r1', reply: true });
  await tick();
  assert.equal(delivered.length, 2);
});

async function bridgeStage(t, agentIds, onTurn) {
  const dataRoot = await mkdtemp(join(tmpdir(), 'bridge-room-stall-'));
  const node = new Node('bridge-stall-test');
  const sessions = new Map();
  let seq = 0;
  const driver = {
    owns: key => agentIds.some(a => key.startsWith(`${a}/`)),
    agents: async () => agentIds.map(id => ({ id, label: id })),
    sessions: () => [...sessions.values()].map(({ key, agent, busy }) => ({ key, agent, label: agent, cwd: '/w', busy })),
    describe: key => {
      const s = sessions.get(key);
      return s ? { key, agent: s.agent, label: s.agent, cwd: '/w', busy: s.busy } : undefined;
    },
    idle: key => !(sessions.get(key)?.busy ?? false),
    open: async agent => {
      const key = `${agent}/${++seq}`;
      sessions.set(key, { key, agent, busy: false });
      return key;
    },
    deliver: async (key, id, text) => {
      const s = sessions.get(key);
      s.busy = true;
      peers.took(key, id);
      queueMicrotask(async () => {
        peers.started(key);
        try {
          const out = await onTurn({
            agent: s.agent,
            key,
            text,
            call: (tool, args) => peers.call(key, tool, args),
          });
          if (typeof out === 'string') peers.said(key, out);
          peers.ended(key, 'completed');
        } catch (err) {
          peers.ended(key, 'failed', err?.message ?? String(err));
        } finally {
          s.busy = false;
          peers.rested(key);
        }
      });
      return { accepted: true };
    },
    stop: async () => {},
  };
  const peers = new Peers([driver], { logger: { warn() {} } });
  const rooms = new Rooms({ node, peers, dataRoot, logger: { warn() {} } });
  peers.rooms = rooms;
  t.after(async () => {
    await rooms.dispose();
    await rm(dataRoot, { recursive: true, force: true });
  });
  return { rooms, peers };
}

test('leader closing reply mentioning @role wakes the assigned teammate', async t => {
  const woken = [];
  const { rooms } = await bridgeStage(t, ['a', 'b'], async ({ agent, text }) => {
    woken.push({ agent, text });
    if (agent === 'a' && /opened a room/.test(text)) {
      return '收到，分工如下：@干事 请先整理接口文档。';
    }
    if (agent === 'b') {
      return '明白，我这就开始整理接口文档。';
    }
    return 'PASS';
  });

  await rooms.open({
    title: '分工测试',
    agents: ['a', 'b'],
    roles: { a: '统领 · 拆解派单', b: '干事 · 写接口文档' },
    first: ['a'],
    text: '把登录模块整理一下',
  });
  await tick(120);

  assert.ok(woken.some(w => w.agent === 'a' && /opened a room/.test(w.text)), 'leader woke on open');
  assert.ok(woken.some(w => w.agent === 'b' && /@干事/.test(w.text)), 'teammate woke on leader @role mention');
});

test('for-assigned task force-assigns idle owner without waiting for busy peers, and falls back when dropped', async t => {
  const seen = [];
  let bOfferCount = 0;
  let releaseA;
  const aBusyGate = new Promise(resolve => { releaseA = resolve; });

  const { rooms } = await bridgeStage(t, ['a', 'b'], async ({ agent, text, call }) => {
    seen.push({ agent, text });
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', {
        add: [
          { title: 'A job', for: 'a' },
          { title: 'B job', for: 'b' },
        ],
      });
      const idA = /- (t\w+) "A job"/.exec(view)[1];
      await call('work', { take: idA });
      // Keep A busy while B receives and initially ignores the offer for B job.
      await aBusyGate;
      await call('work', { done: 'A finished' });
      return 'A done';
    }
    if (agent === 'b') {
      bOfferCount += 1;
      if (bOfferCount === 1) {
        assert.match(text, /This task is assigned to you/);
        // First time: B replies without calling take.
        return '好的收到';
      }
      if (bOfferCount === 2) {
        // Force-assigned immediately even while A is still busy!
        assert.match(text, /so it is yours/);
        await call('work', { drop: 'cannot do B job' });
        releaseA();
        return 'dropped';
      }
    }
    if (agent === 'a' && /has work nobody is doing.*B job|Nobody took.*B job/.test(text)) {
      const idB = /(t\w+) "B job"/.exec(text)[1];
      if (/has work nobody is doing/.test(text)) await call('work', { take: idB });
      await call('work', { done: 'A rescued B job' });
      return 'rescued';
    }
    return 'PASS';
  });

  await rooms.open({
    title: '并行派单',
    agents: ['a', 'b'],
    first: ['a'],
    text: '做两件事',
  });
  await tick(250);

  assert.equal(bOfferCount, 2, 'B was offered once and then force-assigned while A was still busy');
  assert.ok(seen.some(s => s.agent === 'a' && /B job/.test(s.text)), 'A was able to pick up B job after B dropped it');
});
