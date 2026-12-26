// EHShield v1 client + in-app SOCKS5 bridge (see PROTOCOL.md).
//
// The app starts a loopback SOCKS5 server; every CONNECT is tunnelled through a
// PSK-authenticated, AES-256-GCM encrypted connection to the EHShield server,
// which opens the connection to e-hentai.org / exhentai.org.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as c;

const List<int> _aad = <int>[0x65, 0x68, 0x73, 0x68, 0x69, 0x65, 0x6c, 0x64, 0x2d, 0x76, 0x31]; // "ehshield-v1"

final Random _rnd = Random.secure();
Uint8List _randomBytes(int n) {
  final b = Uint8List(n);
  for (int i = 0; i < n; i++) {
    b[i] = _rnd.nextInt(256);
  }
  return b;
}

List<int> _hmac(List<int> key, List<int> data) => c.Hmac(c.sha256, key).convert(data).bytes;

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  int d = 0;
  for (int i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

/// HKDF-SHA256 (RFC 5869) — implemented directly on HMAC to avoid depending on
/// a specific crypto package API.
List<int> hkdfSha256(List<int> ikm, List<int> salt, String info, int length) {
  final prk = c.Hmac(c.sha256, salt.isEmpty ? List<int>.filled(32, 0) : salt).convert(ikm).bytes;
  final out = <int>[];
  List<int> t = const <int>[];
  int counter = 1;
  final infoBytes = utf8.encode(info);
  while (out.length < length) {
    t = c.Hmac(c.sha256, prk).convert(<int>[...t, ...infoBytes, counter]).bytes;
    out.addAll(t);
    counter++;
  }
  return out.sublist(0, length);
}

/// 32-byte PSK from hex (64 chars) or base64.
List<int> parseEhShieldPsk(String raw) {
  final s = raw.trim();
  if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(s)) {
    return <int>[for (int i = 0; i < 64; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
  }
  final b = base64.decode(s);
  if (b.length != 32) {
    throw const FormatException('EHShield PSK must be 32 bytes (hex or base64)');
  }
  return b;
}

/// Splits a "host:port" setting value.
({String host, int port}) parseHostPort(String addr, int defaultPort) {
  final s = addr.trim();
  final i = s.lastIndexOf(':');
  if (i < 0) return (host: s, port: defaultPort);
  return (host: s.substring(0, i), port: int.tryParse(s.substring(i + 1)) ?? defaultPort);
}

class _ByteReader {
  final List<List<int>> _chunks = <List<int>>[];
  int _len = 0;
  bool _eof = false;
  Completer<void>? _signal;

  _ByteReader(Stream<Uint8List> stream) {
    stream.listen(
      (d) {
        _chunks.add(d);
        _len += d.length;
        _wake();
      },
      onDone: () {
        _eof = true;
        _wake();
      },
      onError: (_) {
        _eof = true;
        _wake();
      },
      cancelOnError: true,
    );
  }

  void _wake() {
    final s = _signal;
    _signal = null;
    if (s != null && !s.isCompleted) s.complete();
  }

  Future<void> _wait() {
    // NOTE: must not short-circuit on _len > 0 — read(n) only calls _wait() while
    // _len < n, so returning an already-completed future here spins forever and
    // freezes the UI isolate.
    if (_eof) return Future<void>.value();
    _signal ??= Completer<void>();
    return _signal!.future;
  }

  Uint8List _take() {
    final b = BytesBuilder(copy: false);
    for (final c in _chunks) {
      b.add(c);
    }
    final all = b.toBytes();
    _chunks.clear();
    _len = 0;
    return all;
  }

  Future<Uint8List> read(int n) async {
    while (_len < n) {
      if (_eof) throw const SocketException('EOF');
      await _wait();
    }
    final all = _take();
    final out = Uint8List.fromList(all.sublist(0, n));
    if (all.length > n) {
      final rest = all.sublist(n);
      _chunks.add(rest);
      _len = rest.length;
    }
    return out;
  }

  Future<Uint8List?> any() async {
    while (_len == 0) {
      if (_eof) return null;
      await _wait();
    }
    return _take();
  }
}

class EhShieldTunnel {
  final Socket socket;
  final _ByteReader reader;
  final List<int> c2sKey;
  final List<int> s2cKey;
  final AesGcm _gcm = AesGcm.with256bits();
  int _tx = 0;
  int _rx = 0;
  bool _dead = false;

  void Function(Uint8List data)? onData;
  void Function()? onDone;

  EhShieldTunnel._(this.socket, this.reader, this.c2sKey, this.s2cKey);

  static Future<EhShieldTunnel> connect({
    required String serverHost,
    required int serverPort,
    required List<int> psk,
    required String targetHost,
    required int targetPort,
  }) async {
    final socket = await Socket.connect(serverHost, serverPort, timeout: const Duration(seconds: 12));
    socket.setOption(SocketOption.tcpNoDelay, true);
    final reader = _ByteReader(socket);

    final cn = _randomBytes(32);
    socket.add(<int>[
      ...cn,
      ..._hmac(psk, <int>[...utf8.encode('ehshield-v1/hello'), ...cn]),
    ]);

    final acc = await reader.read(64);
    final sn = acc.sublist(0, 32);
    final want = _hmac(psk, <int>[...utf8.encode('ehshield-v1/accept'), ...cn, ...sn]);
    if (!_equal(acc.sublist(32), want)) {
      socket.destroy();
      throw const SocketException('EHShield handshake rejected');
    }

    final sk = hkdfSha256(psk, <int>[...cn, ...sn], 'ehshield-v1/session', 32);
    final t = EhShieldTunnel._(
      socket,
      reader,
      hkdfSha256(sk, const <int>[], 'ehshield-v1/c2s', 32),
      hkdfSha256(sk, const <int>[], 'ehshield-v1/s2c', 32),
    );

    final hb = utf8.encode(targetHost);
    final payload = <int>[
      (hb.length >> 8) & 0xff, hb.length & 0xff,
      ...hb,
      (targetPort >> 8) & 0xff, targetPort & 0xff,
    ];
    await t._send(0x01, payload);

    final reply = await t._readFrame();
    if (reply.$1 != 0x05) {
      socket.destroy();
      throw SocketException('EHShield connect to $targetHost:$targetPort refused');
    }

    unawaited(t._rxLoop());
    return t;
  }

  void _add(List<int> bytes) {
    if (_dead) return;
    try {
      socket.add(bytes);
    } catch (_) {
      _close();
    }
  }

  Future<void> _send(int type, List<int> payload) async {
    final padLen = _rnd.nextInt(65);
    final plain = Uint8List(2 + payload.length + padLen);
    plain[0] = type;
    plain[1] = padLen;
    plain.setRange(2, 2 + payload.length, payload);
    for (int i = 0; i < padLen; i++) {
      plain[2 + payload.length + i] = _rnd.nextInt(256);
    }
    final nonce = _nonce(_tx++);
    final box = await _gcm.encrypt(plain, secretKey: SecretKey(c2sKey), nonce: nonce, aad: _aad);
    final ct = <int>[...box.cipherText, ...box.mac.bytes];
    final head = <int>[(ct.length >> 8) & 0xff, ct.length & 0xff];
    _add(<int>[...head, ...ct]);
  }

  Future<(int, Uint8List)> _readFrame() async {
    final h = await reader.read(2);
    final len = (h[0] << 8) | h[1];
    if (len < 17 || len > 65535) throw const SocketException('EHShield bad frame');
    final body = await reader.read(len);
    final ct = body.sublist(0, len - 16);
    final mac = body.sublist(len - 16);
    final nonce = _nonce(_rx++);
    final clear = await _gcm.decrypt(
      SecretBox(ct, nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(s2cKey),
      aad: _aad,
    );
    final padLen = clear[1];
    return (clear[0], Uint8List.fromList(clear.sublist(2, clear.length - padLen)));
  }

  Uint8List _nonce(int counter) {
    final b = Uint8List(12);
    final d = ByteData.sublistView(b);
    d.setUint32(0, 0, Endian.big);
    d.setUint64(4, counter, Endian.little);
    return b;
  }

  Future<void> _rxLoop() async {
    try {
      while (!_dead) {
        final (type, payload) = await _readFrame();
        if (type == 0x02) {
          onData?.call(payload);
        } else if (type == 0x03 || type == 0x06) {
          break;
        }
      }
    } catch (_) {
      // fall through
    }
    _close();
  }

  static const int _maxDataChunk = 32768;

  Future<void> sendData(List<int> data) async {
    if (data.length <= _maxDataChunk) {
      await _send(0x02, data);
      return;
    }
    for (int off = 0; off < data.length; off += _maxDataChunk) {
      final int end = off + _maxDataChunk > data.length ? data.length : off + _maxDataChunk;
      await _send(0x02, data.sublist(off, end));
    }
  }

  Future<void> close() async {
    if (_dead) return;
    try {
      await _send(0x03, const <int>[]);
    } catch (_) {}
    _close();
  }

  void _close() {
    if (_dead) return;
    _dead = true;
    try {
      socket.destroy();
    } catch (_) {}
    onDone?.call();
  }
}

/// Loopback SOCKS5 front-end for [EhShieldTunnel].
class EhShieldBridge {
  EhShieldBridge._();
  static final EhShieldBridge instance = EhShieldBridge._();

  ServerSocket? _server;
  String? _key;
  String _host = '';
  int _port = 0;
  List<int> _psk = const <int>[];

  int? get port => _server?.port;

  /// Start (or restart, if the config changed) the bridge; returns its port.
  Future<int> ensureStarted({required String serverAddress, required String pskText}) async {
    final addr = parseHostPort(serverAddress, 18443);
    final psk = parseEhShieldPsk(pskText);
    final key = '${addr.host}:${addr.port}|${pskText.trim()}';
    if (_server != null && _key == key) return _server!.port;

    await stop();
    _host = addr.host;
    _port = addr.port;
    _psk = psk;
    _key = key;

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    _server = server;
    server.listen((client) {
      unawaited(_handle(client));
    }, onError: (_) {});
    return server.port;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _key = null;
    await s?.close();
  }

  Future<void> _handle(Socket client) async {
    client.setOption(SocketOption.tcpNoDelay, true);
    final reader = _ByteReader(client);
    try {
      // greeting
      final g = await reader.read(2);
      await reader.read(g[1]);
      client.add(const <int>[5, 0]);
      // request
      final head = await reader.read(4);
      if (head[1] != 1) {
        client.destroy();
        return;
      }
      String host;
      if (head[3] == 1) {
        host = (await reader.read(4)).join('.');
      } else if (head[3] == 3) {
        final l = (await reader.read(1))[0];
        host = utf8.decode(await reader.read(l));
      } else {
        client.destroy();
        return;
      }
      final pb = await reader.read(2);
      final targetPort = (pb[0] << 8) | pb[1];

      final tunnel = await EhShieldTunnel.connect(
        serverHost: _host,
        serverPort: _port,
        psk: _psk,
        targetHost: host,
        targetPort: targetPort,
      );
      client.add(const <int>[5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);

      tunnel.onData = (d) {
        try {
          client.add(d);
        } catch (_) {}
      };
      tunnel.onDone = () {
        try {
          client.destroy();
        } catch (_) {}
      };
      // client -> tunnel
      unawaited(() async {
        try {
          while (true) {
            final d = await reader.any();
            if (d == null) {
              await tunnel.close();
              break;
            }
            await tunnel.sendData(d);
          }
        } catch (_) {
          await tunnel.close();
        }
      }());
    } catch (_) {
      try {
        client.destroy();
      } catch (_) {}
    }
  }
}
