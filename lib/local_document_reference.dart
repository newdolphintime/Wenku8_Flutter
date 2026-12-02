import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'local_document_input.dart';

/// Only an opaque native grant and content identity are durable. A descriptor
/// path is valid within one operation and must never enter book metadata.
class LocalDocumentSource {
  const LocalDocumentSource({
    required this.reference,
    required this.size,
    required this.modified,
    required this.digest,
  });
  final String reference, digest;
  final int size, modified;
  Map<String, Object> toJson() => {
    'reference': reference,
    'size': size,
    'modified': modified,
    'digest': digest,
  };
  factory LocalDocumentSource.fromJson(Object? raw) {
    if (raw is! Map ||
        raw['reference'] is! String ||
        (raw['reference'] as String).isEmpty ||
        raw['size'] is! int ||
        raw['size'] <= 0 ||
        raw['modified'] is! int ||
        raw['digest'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(raw['digest'])) {
      throw const FormatException('原文件关联记录有误，请重新定位原文件');
    }
    return LocalDocumentSource(
      reference: raw['reference'],
      size: raw['size'],
      modified: raw['modified'],
      digest: raw['digest'],
    );
  }
}

abstract class LocalDocumentAccess {
  Future<LocalDocumentSource> inspect(String reference);
  Future<T> withInput<T>(
    LocalDocumentSource source,
    Future<T> Function(LocalDocumentInput input) read,
  );
  Stream<List<int>> bytes(LocalDocumentSource source);
}

/// Metadata captured while the read-only input is already open. The import
/// worker adds its exact content digest before this becomes durable metadata.
typedef LocalDocumentHeader = ({String reference, int size, int modified});

/// Optional import capability. Existing access implementations keep their
/// inspect/validated-read contract; platform imports avoid closing and reopening
/// the original between identifying and parsing it.
abstract interface class LocalDocumentImportAccess {
  Future<T> withFreshInput<T>(
    String reference,
    Future<T> Function(LocalDocumentInput input, LocalDocumentHeader header)
    read,
  );
}

Future<String> _documentDigest(LocalDocumentInput input) async =>
    (await sha256.bind(input.bytes()).first).toString();

class _PooledDocumentLease {
  _PooledDocumentLease(this.key, this.raw, this.input);
  final String key;
  final Map<String, dynamic> raw;
  final LocalDocumentInput input;
  int activeCount = 0;
  Timer? idleTimer;
  bool closed = false;
}

class PlatformLocalDocumentAccess
    implements LocalDocumentAccess, LocalDocumentImportAccess {
  static const _channel = MethodChannel('org.mewx.wenku8/book_documents');
  static const _maxPooledLeases = 2;
  static const _leaseIdleTimeout = Duration(seconds: 20);
  static final _pooledLeases = <String, _PooledDocumentLease>{};
  static final _openingLeases = <String, Future<_PooledDocumentLease>>{};

  static String _leaseKey(LocalDocumentSource source) =>
      '${source.reference}|${source.size}|${source.modified}|${source.digest}';

  static void closePooledLeases() {
    for (final lease in _pooledLeases.values.toList()) {
      lease.idleTimer?.cancel();
      lease.idleTimer = null;
      if (lease.activeCount == 0 && !lease.closed) {
        lease.closed = true;
        _pooledLeases.remove(lease.key);
        unawaited(
          _channel
              .invokeMethod<void>('closeLinkedDocument', {
                'lease': lease.raw['lease'],
              })
              .catchError((Object _) {}),
        );
      }
    }
  }

  Future<Map<String, dynamic>> _open(
    String reference, {
    LocalDocumentSource? expected,
    bool computeDigest = false,
  }) async =>
      (await _channel.invokeMapMethod<String, dynamic>('openLinkedDocument', {
        'reference': reference,
        if (expected != null) ...expected.toJson(),
        if (computeDigest) 'computeDigest': true,
      }))!;
  Future<void> _close(Map lease) => _channel.invokeMethod<void>(
    'closeLinkedDocument',
    {'lease': lease['lease']},
  );

  Future<_PooledDocumentLease> _acquirePooled(
    LocalDocumentSource source,
  ) async {
    final key = _leaseKey(source);
    final existing = _pooledLeases.remove(key);
    if (existing != null && !existing.closed) {
      existing.idleTimer?.cancel();
      existing.idleTimer = null;
      _pooledLeases[key] = existing;
      existing.activeCount++;
      return existing;
    }
    final opening = _openingLeases[key];
    if (opening != null) {
      final lease = await opening;
      if (!lease.closed) {
        lease.idleTimer?.cancel();
        lease.idleTimer = null;
        lease.activeCount++;
        return lease;
      }
    }
    late final Future<_PooledDocumentLease> future;
    future = () async {
      final raw = await _open(source.reference, expected: source);
      final lease = _PooledDocumentLease(key, raw, _input(raw));
      while (_pooledLeases.length >= _maxPooledLeases) {
        final evictKey = _pooledLeases.entries
            .where((e) => e.value.activeCount == 0)
            .map((e) => e.key)
            .firstOrNull;
        if (evictKey == null) break;
        final evicted = _pooledLeases.remove(evictKey)!;
        evicted.idleTimer?.cancel();
        if (!evicted.closed) {
          evicted.closed = true;
          unawaited(_close(evicted.raw).catchError((Object _) {}));
        }
      }
      _pooledLeases[key] = lease;
      return lease;
    }();
    _openingLeases[key] = future;
    try {
      final lease = await future;
      lease.idleTimer?.cancel();
      lease.idleTimer = null;
      lease.activeCount++;
      return lease;
    } finally {
      if (identical(_openingLeases[key], future)) {
        _openingLeases.remove(key);
      }
    }
  }

  void _releasePooled(_PooledDocumentLease lease, {bool invalidate = false}) {
    lease.activeCount = (lease.activeCount - 1).clamp(0, 1 << 20);
    if (invalidate) {
      if (identical(_pooledLeases[lease.key], lease)) {
        _pooledLeases.remove(lease.key);
      }
      lease.idleTimer?.cancel();
      lease.idleTimer = null;
      if (lease.activeCount == 0 && !lease.closed) {
        lease.closed = true;
        unawaited(_close(lease.raw).catchError((Object _) {}));
      }
      return;
    }
    if (lease.activeCount == 0 && !lease.closed) {
      if (!identical(_pooledLeases[lease.key], lease)) {
        lease.closed = true;
        unawaited(_close(lease.raw).catchError((Object _) {}));
        return;
      }
      lease.idleTimer?.cancel();
      lease.idleTimer = Timer(_leaseIdleTimeout, () {
        if (lease.activeCount == 0 && !lease.closed) {
          if (identical(_pooledLeases[lease.key], lease)) {
            _pooledLeases.remove(lease.key);
          }
          lease.closed = true;
          unawaited(_close(lease.raw).catchError((Object _) {}));
        }
      });
    }
  }

  @override
  Future<LocalDocumentSource> inspect(String reference) async {
    final lease = await _open(reference, computeDigest: Platform.isAndroid);
    try {
      final input = _input(lease);
      final digest =
          input.verifiedDigest ??
          await compute(
            _documentDigest,
            input,
            debugLabel: 'local-original-identity',
          );
      return LocalDocumentSource.fromJson({
        ...lease,
        'reference': reference,
        'digest': digest,
      });
    } finally {
      await _close(lease);
    }
  }

  LocalDocumentInput _input(Map lease) => lease['descriptor'] is int
      ? LocalDocumentInput.descriptor(
          lease['descriptor'],
          lease['size'],
          verifiedDigest: lease['digest'] as String?,
        )
      : LocalDocumentInput.file(lease['path'] as String);

  @override
  Future<T> withFreshInput<T>(
    String reference,
    Future<T> Function(LocalDocumentInput input, LocalDocumentHeader header)
    read,
  ) async {
    final lease = await _open(reference, computeDigest: Platform.isAndroid);
    try {
      return await read(_input(lease), (
        reference: reference,
        size: lease['size'] as int,
        modified: lease['modified'] as int,
      ));
    } on FileSystemException {
      throw const FormatException('无法原位读取这份原文件，请重新定位，或选择「复制到应用」');
    } finally {
      await _close(lease);
    }
  }

  @override
  Future<T> withInput<T>(
    LocalDocumentSource source,
    Future<T> Function(LocalDocumentInput input) read,
  ) async {
    final lease = await _acquirePooled(source);
    var invalidate = false;
    try {
      return await read(lease.input);
    } on FileSystemException {
      invalidate = true;
      throw const FormatException('无法原位读取这份原文件，请重新定位，或选择「复制到应用」');
    } on FormatException {
      invalidate = true;
      rethrow;
    } catch (_) {
      invalidate = true;
      rethrow;
    } finally {
      _releasePooled(lease, invalidate: invalidate);
    }
  }

  @override
  Stream<List<int>> bytes(LocalDocumentSource source) async* {
    final lease = await _open(source.reference, expected: source);
    try {
      yield* _input(lease).bytes();
    } finally {
      await _close(lease);
    }
  }
}
