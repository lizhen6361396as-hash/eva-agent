// A room opened through the shipped bridge resolves role names without throwing.
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { Rooms } from '../bridge/dsh-go-bridge/lib/agents/rooms.js';
import { Node } from '../bridge/dsh-go-bridge/lib/hive/node.js';

test('bridge room-open accepts agents and role names', async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'bridge-room-roles-'));
  const node = new Node('bridge-room-test');
  const peers = {
    around: async () => ({
      agents: [
        { id: 'codex', agent: 'codex', label: 'Codex', host: 'bridge-room-test' },
        { id: 'claude', agent: 'claude', label: 'Claude', host: 'bridge-room-test' },
      ],
    }),
  };
  const rooms = new Rooms({ node, peers, dataRoot, logger: { warn() {} } });
  t.after(async () => {
    await rooms.dispose();
    await rm(dataRoot, { recursive: true, force: true });
  });

  const id = await rooms.open({
    title: '评审',
    agents: ['codex', 'claude'],
    roles: { codex: '统领', claude: '干事' },
    each: true,
    text: '看看',
  });

  assert.match(id, /^[a-z0-9]{5}$/);
});
