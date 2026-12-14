'use strict'

// npm 12 bundles tar 7, whose HIGH CVEs are fixed only in tar 8. tar 8 is a
// new API: without `file`, its commands return promises and web streams, and
// npm 12 (pacote, libnpmdiff, node-gyp, `npm pack`, `npm stage download`)
// calls them as tar 7 Node.js streams. This module sits where npm requires
// `tar` and gives those calls the tar 7 shapes they use, on top of tar 8. All
// parsing, path checks and writing are tar 8's; this file only moves data.
//
// What npm calls, and what it gets here:
// - x()/extract() with no file: a Writable. It emits 'end' when tar 8 has
//   finished writing, and 'finish' after that, so `pipe()` and `pipeline()`
//   both wait for the extraction (pacote listens for 'end', node-gyp uses
//   pipeline()).
// - t()/list() with no file: a sink whose end() reads the whole archive
//   synchronously, as tar 7's Minipass parser did. npm reads results right
//   after end() (lib/utils/tar.js, lib/commands/stage/download.js,
//   libnpmdiff/lib/untar.js). Entries are emitters with 'data', 'end',
//   resume() and concat().
// - c()/create() with no file: a Node.js Readable, with concat().
//   onWriteEntry gets `entry.stat` (size, nlink, mode) as in tar 7, and an
//   entry whose `absolute` the callback changed is read from the new path.
// With `file`, each command is tar 8's own and returns its promise.

const fs = require('node:fs')
const { PassThrough, Readable, Writable } = require('node:stream')
const { buffer } = require('node:stream/consumers')
const { EventEmitter } = require('node:events')

// tar 8, installed beside this file in ./node_modules/tar. Looked up from
// here, so that ./node_modules comes first; without it the lookup finds this
// module, and the version check below stops it.
const here = { paths: [__dirname] }
const real = require(require.resolve('tar', here))
const realVersion = require(require.resolve('tar/package.json', here)).version

if (Number(realVersion.split('.')[0]) < 8 || typeof real.entriesSync !== 'function') {
  throw new Error(`npm's tar adapter needs tar 8 in ${__dirname}/node_modules/tar, found ${realVersion}`)
}

const unsupported = what =>
  new TypeError(`${what} is not available through npm's tar 8 adapter (php-base/common/npm-tar8)`)

const settle = (promise, cb) => {
  if (typeof cb === 'function') {
    promise.then(() => cb(), cb)
  }
  return promise
}

const hasFile = opt => opt.file !== undefined || opt.f !== undefined

// tar 7 took (opt, files, cb), (opt, cb) and (opt).
const args = (opt, files, cb) => {
  if (typeof opt === 'function') {
    return [{}, undefined, opt]
  }
  if (typeof files === 'function') {
    return [opt || {}, undefined, files]
  }
  return [opt || {}, files, cb]
}

class Extract extends Writable {
  #input = new PassThrough()
  #done

  constructor (opt, files) {
    super()
    this.#done = real.extract({ ...opt, input: this.#input }, files)
    this.#done.catch(er => this.destroy(er))
  }

  _write (chunk, encoding, cb) {
    if (this.#input.write(chunk)) {
      cb()
    } else {
      this.#input.once('drain', () => cb())
    }
  }

  _final (cb) {
    this.#input.end()
    this.#done.then(() => {
      this.emit('end')
      cb()
    }, cb)
  }

  _destroy (er, cb) {
    this.#input.destroy()
    cb(er)
  }
}

const extract = (...a) => {
  const [opt, files, cb] = args(...a)
  if (opt.sync) {
    if (!hasFile(opt)) {
      throw unsupported('a sync extract stream')
    }
    return real.extractSync(opt, files)
  }
  if (hasFile(opt)) {
    return settle(real.extract(opt, files), cb)
  }
  return new Extract(opt, files)
}

// A tar 8 ReadEntrySync, as a tar 7 ReadEntry: its fields, and its body as
// 'data' and 'end' events once the listeners are on, or as concat().
class Entry extends EventEmitter {
  #source
  #body

  constructor (source) {
    super()
    this.#source = source
    for (const key of ['path', 'type', 'size', 'mode', 'uid', 'gid', 'uname', 'gname',
      'mtime', 'atime', 'ctime', 'linkpath', 'devmaj', 'devmin', 'header']) {
      this[key] = source[key]
    }
  }

  #read () {
    if (this.#body === undefined) {
      const bytes = this.#source.bytes()
      this.#body = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength)
    }
    return this.#body
  }

  resume () {
    return this
  }

  concat () {
    try {
      return Promise.resolve(this.#read())
    } catch (er) {
      return Promise.reject(er)
    }
  }

  // Called once the filter and onentry have seen the entry, before the
  // reader moves on: tar 8 drops a body that is not read by then.
  flush () {
    if (this.listenerCount('data') > 0) {
      const body = this.#read()
      if (body.length > 0) {
        this.emit('data', body)
      }
    }
    this.emit('end')
  }
}

class List extends EventEmitter {
  #opt
  #chunks = []
  #ended = false

  constructor (opt) {
    super()
    this.#opt = opt
  }

  write (chunk) {
    if (this.#ended) {
      throw new Error('write after end')
    }
    this.#chunks.push(typeof chunk === 'string' ? Buffer.from(chunk) : chunk)
    return true
  }

  end (chunk) {
    if (chunk !== undefined && chunk !== null) {
      this.write(chunk)
    }
    this.#ended = true
    const opt = this.#opt
    const onentry = opt.onentry || opt.onReadEntry || opt.onEntry
    try {
      const data = Buffer.concat(this.#chunks)
      this.#chunks = []
      for (const source of real.entriesSync(data, { onwarn: opt.onwarn, strict: opt.strict, file: opt.file })) {
        const entry = new Entry(source)
        if (opt.filter && !opt.filter(entry.path, entry)) {
          continue
        }
        if (onentry) {
          onentry(entry)
        }
        entry.flush()
      }
    } catch (er) {
      this.emit('error', er)
      return this
    }
    this.emit('end')
    this.emit('finish')
    this.emit('close')
    return this
  }
}

const list = (...a) => {
  const [opt, files, cb] = args(...a)
  if (hasFile(opt)) {
    return opt.sync ? real.listSync(opt, files) : settle(real.list(opt, files), cb)
  }
  if (files !== undefined && files.length > 0) {
    throw unsupported('a list stream of named files')
  }
  return new List(opt)
}

// tar 7's onWriteEntry got `entry.stat` and could point `entry.absolute` at
// another file; tar 8's entry has size, nlink and mode itself, and a body
// that is already read.
const onWriteEntry = callback => async entry => {
  const absolute = entry.absolute
  const stat = {}
  for (const key of ['size', 'nlink', 'mode']) {
    Object.defineProperty(stat, key, {
      enumerable: true,
      get: () => entry[key],
      set: value => {
        entry[key] = value
      },
    })
  }
  Object.defineProperty(entry, 'stat', { value: stat, configurable: true })
  await callback(entry)
  if (entry.absolute !== absolute) {
    const body = await fs.promises.readFile(entry.absolute)
    entry.body = new Uint8Array(body.buffer, body.byteOffset, body.byteLength)
    entry.size = body.byteLength
  }
}

const create = (...a) => {
  const [given, files, cb] = args(...a)
  const opt = typeof given.onWriteEntry === 'function'
    ? { ...given, onWriteEntry: onWriteEntry(given.onWriteEntry) }
    : given
  if (opt.sync) {
    if (!hasFile(opt)) {
      throw unsupported('a sync create stream')
    }
    return real.createSync(opt, files)
  }
  if (hasFile(opt)) {
    return settle(real.create(opt, files), cb)
  }
  const stream = Readable.fromWeb(real.create(opt, files))
  stream.concat = () => buffer(stream)
  return stream
}

module.exports = {
  ...real,
  x: extract,
  extract,
  t: list,
  list,
  c: create,
  create,
}
