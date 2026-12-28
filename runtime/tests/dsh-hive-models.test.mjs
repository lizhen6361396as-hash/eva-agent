import assert from 'node:assert/strict';
import test from 'node:test';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';

const flash = { provider: 'deepseek', model: 'deepseek-v4.1-flash' };
const astra = { provider: 'relay', model: 'gpt-6.3-astra' };
const high = { ...flash, reasoningEffort: 'high' };

function hive(defaultSelection, resolveModelInfo) {
  const live = new Map(), selected = [], prompted = [];
  let created = 0;
  const add = (id, initial = defaultSelection) => {
    let current = initial;
    const agent = {
      id,
      status: 'running',
      session: { id, header: { cwd: '/phone', origin: 'user' }, snapshotEvents: () => [] },
      ctx: { plugin() {} },
      model: {
        current: () => current && { ...current },
        select: selection => { current = selection; selected.push({ id, ...selection }); },
      },
    };
    live.set(id, agent);
    return agent;
  };
  const ctx = {
    on: () => () => {},
    get(name) {
      if (name === 'agents') return { get: id => live.get(id), list: () => [...live.values()] };
      if (name === 'sessionController') return {
        create: async () => { const sessionId = `s${++created}`; add(sessionId); return { sessionId }; },
        resolveAgent: async sessionId => ({ agent: live.get(sessionId) }),
        prompt: async ({ sessionId }) => { prompted.push(live.get(sessionId).model.current()); },
      };
      if (name === 'llm') return {
        listProviders: () => [{ id: 'deepseek', name: 'DeepSeek' }, { id: 'relay', name: 'Relay' }],
        listModels: async provider => provider === 'deepseek'
          ? [{ provider, id: 'deepseek-v4.1-flash', name: 'DeepSeek V4.1 Flash' }]
          : [{ provider, id: 'gpt-6.3-astra', name: 'GPT 6.3 Astra' }],
        resolveModelInfo: resolveModelInfo ?? (async (provider, model) => provider === flash.provider && model === flash.model
          ? { reasoning: { efforts: [{ id: 'high' }, { id: 'low' }] } }
          : {}),
      };
      return undefined;
    },
  };
  const { driver } = mountDshPeer(ctx, { getPeers: () => undefined, wanted: () => true });
  return { driver, add, selected, prompted };
}

test('DSH exposes its configured models as Hive agents and applies the chosen model to that seat', async () => {
  const { driver, selected } = hive(high);
  const agents = await driver.agents();
  assert.deepEqual(agents.map(agent => agent.id), ['dsh', 'dsh:deepseek:deepseek-v4.1-flash', 'dsh:relay:gpt-6.3-astra']);
  assert.match(agents.find(agent => agent.id === 'dsh:deepseek:deepseek-v4.1-flash').label, /DeepSeek V4.1 Flash/);
  assert.match(agents.find(agent => agent.id === 'dsh:relay:gpt-6.3-astra').label, /GPT 6.3 Astra/);

  const first = await driver.open('dsh:relay:gpt-6.3-astra', '/phone');
  assert.equal(first, 'dsh/s1');
  assert.deepEqual(selected, [{ id: 's1', provider: 'relay', model: 'gpt-6.3-astra' }]);

  const plain = await driver.open('dsh', '/phone');
  assert.equal(plain, 'dsh/s2');
  assert.equal(selected.length, 1, 'the plain DSH agent keeps the host default model');
});

test('Hive ignores unsupported saved seat efforts but retains valid overrides', async () => {
  const { driver, selected } = hive(high);
  const key = await driver.open('dsh:relay:gpt-6.3-astra', '/phone', undefined, { effort: 'high' });
  assert.deepEqual(selected.at(-1), { id: 's1', ...astra });
  assert.deepEqual(await driver.setEffort(key, 'high'), { effort: null });

  await driver.setModel(key, `${flash.provider}/${flash.model}`);
  assert.deepEqual(await driver.setEffort(key, 'low'), { effort: 'low' });
  await driver.setModel(key, `${flash.provider}/${flash.model}`);
  assert.deepEqual(selected.at(-1), { id: 's1', ...flash, reasoningEffort: 'low' });
  await driver.setEffort(key, 'unsupported');
  assert.deepEqual(selected.at(-1), { id: 's1', ...flash });
});

test('Hive heals the existing session before delivering its next message, without clearing valid efforts', async () => {
  const { driver, add, selected, prompted } = hive(high);
  add('legacy', { ...astra, reasoningEffort: 'high' });
  add('valid', high);
  const key = await driver.open('dsh:relay:gpt-6.3-astra', '/phone', 'legacy', { effort: 'high' });
  assert.equal(key, 'dsh/legacy');
  await driver.deliver(key, 'r1', 'retry');
  await driver.deliver(key, 'r2', 'next');
  await driver.deliver('dsh/valid', 'r3', 'next');
  assert.deepEqual(prompted, [astra, astra, high]);
  assert.deepEqual(selected, [{ id: 'legacy', ...astra }]);
});

test('clearing an effort and using default reasoning do not need a capability lookup', async () => {
  const { driver, add, prompted } = hive(high, () => assert.fail('unexpected lookup'));
  add('valid');
  assert.deepEqual(await driver.setEffort('dsh/valid', null), { effort: null });
  await driver.deliver('dsh/valid', 'r1', 'next');
  assert.deepEqual(prompted, [flash]);
});

test('a pending effort lookup cannot restore a model the user just left', { timeout: 3000 }, async () => {
  const started = Promise.withResolvers(), lookup = Promise.withResolvers();
  const { driver, add, selected } = hive(flash, () => { started.resolve(); return lookup.promise; });
  const agent = add('live');
  const edit = driver.setEffort('dsh/live', 'high');
  await started.promise;
  agent.model.select(astra);
  lookup.resolve({ reasoning: { efforts: [{ id: 'high' }] } });
  await edit;
  assert.deepEqual(selected, [{ id: 'live', ...astra }]);
});
