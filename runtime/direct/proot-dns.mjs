// PRoot launches import this through NODE_OPTIONS. There Node resolves names
// through glibc, which sends A and AAAA on one socket: a network that refuses
// AAAA fails both (#152). Use Direct's per-family resolver instead. Also guard
// fs.realpath* against tawcroot self-referential /dev/* symlinks so CLI tools
// (such as Gemini CLI) never hang in Node's pure-JS realpath loop. If either
// cannot start, keep native behavior: this must never stop Node from running.
import { installLookup } from './dns.mjs';
import { installTawcrootRealpath } from './tawcroot-realpath.mjs';

try {
  installTawcrootRealpath();
} catch {
  console.error('[dsh-app] tawcroot realpath guard initialization failed; native realpath retained');
}

try {
  installLookup({ resolvConf: '/etc/resolv.conf', hostsFile: '/etc/hosts' });
} catch {
  console.error('[dsh-app] proot DNS initialization failed; native lookup retained');
}
