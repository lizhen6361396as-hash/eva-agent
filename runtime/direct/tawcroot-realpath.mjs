// Guard Node's fs.realpath* APIs against tawcroot self-referential device
// symlinks (e.g. /dev/null -> /dev/null) that cause Node's pure-JS realpath
// implementation to spin forever or native realpath to fail with ELOOP.
import fs from 'node:fs';
import moduleApi from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const INSTALLED = Symbol.for('dsh.tawcrootRealpathInstalled');
const MAX_SYMLINK_HOPS = 40;

function extractEncoding(options) {
  if (typeof options === 'string') return options;
  if (options && typeof options === 'object' && typeof options.encoding === 'string') {
    return options.encoding;
  }
  return 'utf8';
}

function toPathString(input) {
  if (typeof input === 'string') return input;
  if (input instanceof URL) return fileURLToPath(input);
  if (Buffer.isBuffer(input)) return input.toString('utf8');
  if (input instanceof Uint8Array) return Buffer.from(input.buffer, input.byteOffset, input.byteLength).toString('utf8');
  return String(input);
}

function formatResult(resolved, options) {
  const encoding = extractEncoding(options);
  if (encoding === 'buffer') return Buffer.from(resolved, 'utf8');
  if (!encoding || encoding === 'utf8' || encoding === 'utf-8') return resolved;
  return Buffer.from(resolved, 'utf8').toString(encoding);
}

function makeEloopError(targetPath) {
  const err = new Error(`ELOOP: too many symbolic links encountered, realpath '${targetPath}'`);
  err.code = 'ELOOP';
  err.errno = -40;
  err.syscall = 'realpath';
  err.path = targetPath;
  return err;
}

function safeResolveRealpathSync(input, options) {
  const rawPath = toPathString(input);
  const resolvedInput = path.resolve(rawPath);
  const rest = resolvedInput.split('/').filter(Boolean);
  let base = '/';
  let hops = 0;

  while (rest.length > 0) {
    const seg = rest.shift();
    if (!seg || seg === '.') continue;
    if (seg === '..') {
      base = path.dirname(base);
      continue;
    }
    const candidate = base === '/' ? `/${seg}` : `${base}/${seg}`;
    const lst = fs.lstatSync(candidate);
    if (!lst.isSymbolicLink()) {
      base = candidate;
      continue;
    }

    const linkTarget = fs.readlinkSync(candidate);
    const nextPath = path.resolve(path.dirname(candidate), linkTarget);

    // tawcroot passthrough nodes appear as self-referential symlinks whose stat()
    // succeeds (e.g. /dev/null, /dev/zero, /dev/urandom, /dev/tty, /dev/ptmx).
    if (nextPath === candidate) {
      fs.statSync(candidate);
      base = candidate;
      continue;
    }

    hops += 1;
    if (hops > MAX_SYMLINK_HOPS) {
      throw makeEloopError(rawPath);
    }

    const nextSegments = nextPath.split('/').filter(Boolean);
    base = '/';
    rest.unshift(...nextSegments);
  }

  return formatResult(base, options);
}

export function installTawcrootRealpath() {
  if (globalThis[INSTALLED]) return;
  globalThis[INSTALLED] = true;

  const nativeRealpathSync = fs.realpathSync.native || fs.realpathSync;
  const nativeRealpath = fs.realpath.native || fs.realpath;

  function wrappedRealpathSync(p, options) {
    try {
      return options === undefined ? nativeRealpathSync(p) : nativeRealpathSync(p, options);
    } catch (err) {
      if (err && err.code === 'ELOOP') {
        return safeResolveRealpathSync(p, options);
      }
      throw err;
    }
  }
  wrappedRealpathSync.native = nativeRealpathSync;

  function wrappedRealpath(p, options, callback) {
    let opts = options;
    let cb = callback;
    if (typeof opts === 'function') {
      cb = opts;
      opts = undefined;
    }
    const onNative = (err, resolved) => {
      if (!err || err.code !== 'ELOOP') {
        cb(err, resolved);
        return;
      }
      try {
        cb(null, safeResolveRealpathSync(p, opts));
      } catch (fallbackErr) {
        cb(fallbackErr);
      }
    };
    if (opts === undefined) {
      nativeRealpath(p, onNative);
    } else {
      nativeRealpath(p, opts, onNative);
    }
  }
  wrappedRealpath.native = nativeRealpath;

  function wrappedPromisesRealpath(p, options) {
    return new Promise((resolve, reject) => {
      const onDone = (err, resolved) => {
        if (err) reject(err);
        else resolve(resolved);
      };
      if (options === undefined) {
        wrappedRealpath(p, onDone);
      } else {
        wrappedRealpath(p, options, onDone);
      }
    });
  }

  fs.realpathSync = wrappedRealpathSync;
  fs.realpath = wrappedRealpath;
  if (fs.promises) {
    fs.promises.realpath = wrappedPromisesRealpath;
  }
  if (typeof moduleApi.syncBuiltinESMExports === 'function') {
    moduleApi.syncBuiltinESMExports();
  }
}
