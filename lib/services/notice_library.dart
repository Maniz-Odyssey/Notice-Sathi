import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../checklist.dart';
import 'device_store.dart';
import 'firebase_service.dart';

enum NoticeSyncState {
  device('Saved on this device'),
  syncing('Syncing'),
  synced('Synced'),
  pending('Sync pending');

  const NoticeSyncState(this.label);
  final String label;
}

class NoticeLibrary extends ChangeNotifier {
  NoticeLibrary(this.store, this.firebase);

  final DeviceStore store;
  final FirebaseService firebase;
  static const _guest = 'guest';
  Map<String, List<Checklist>> _profiles = {};
  String? _uid;
  int _accountEpoch = 0;
  Future<void> _writes = Future.value();
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _remote;
  Timer? _retry;
  bool _running = false;
  bool _rerun = false;
  bool _closed = false;
  bool dismissedPrompt = false;
  NoticeSyncState status = NoticeSyncState.device;

  List<Checklist> get items =>
      List.unmodifiable(_profiles[_profile(_uid)] ?? []);
  String? get uid => _uid;
  String _profile(String? uid) => uid == null ? _guest : 'account:$uid';
  bool optedIn(String uid) => _profiles.containsKey(_profile(uid));

  Future<void> load() async {
    final data = await store.read('library');
    if (data != null) {
      final root = jsonDecode(data) as Map<String, dynamic>;
      dismissedPrompt = root['dismissedPrompt'] == true;
      _profiles = (root['profiles'] as Map).map(
        (key, rows) => MapEntry(key as String, _decodeRows(rows as List)),
      );
      return;
    }
    final legacy = await store.read('checklists');
    _profiles = {
      _guest: legacy == null ? [] : _decodeRows(jsonDecode(legacy) as List),
    };
    if (legacy != null) await _persist(_profiles);
  }

  List<Checklist> _decodeRows(List rows) =>
      rows.cast<Map<String, dynamic>>().map(Checklist.fromJson).toList();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _persist(Map<String, List<Checklist>> profiles) async {
    await store.write(
      'library',
      jsonEncode({'profiles': profiles, 'dismissedPrompt': dismissedPrompt}),
    );
    _profiles = profiles;
    if (!_closed) notifyListeners();
  }

  Future<void> dismissPrompt() => _serialize(() async {
    dismissedPrompt = true;
    await _persist(_profiles);
  });

  Future<bool> save(
    Checklist value, {
    required String? profileUid,
    String? baseVersion,
    bool revision = false,
  }) async {
    final success = await _serialize(() async {
      if (_uid != profileUid) return false;
      final profile = _profile(_uid);
      final records = [...items];
      final index = records.indexWhere((item) => item.id == value.id);
      if (index == -1) {
        if (baseVersion != null) return false;
        records.add(value);
      } else {
        final existing = records[index];
        if (revision && existing.version != baseVersion) return false;
        records[index] = existing.merge(value);
      }
      await _persist({..._profiles, profile: records});
      return true;
    });
    if (success && !value.notice.demo) unawaited(sync());
    return success;
  }

  Future<void> selectAccount(String? uid, {bool optIn = false}) async {
    if (_closed || (_uid == uid && uid != null && !optIn)) return;
    if (uid != null && firebase.currentUser?.uid != uid) return;
    if (uid != null && !optIn && !optedIn(uid)) return;

    final epoch = ++_accountEpoch;
    // Stop using the previous account as soon as its auth state changes.
    _uid = null;
    _retry?.cancel();
    final remote = _remote;
    _remote = null;
    await remote?.cancel();
    if (epoch != _accountEpoch || _closed) return;
    _setStatus(NoticeSyncState.device);
    if (uid == null || _closed || firebase.currentUser?.uid != uid) return;
    await _serialize(() async {
      if (_closed ||
          epoch != _accountEpoch ||
          firebase.currentUser?.uid != uid) {
        return;
      }
      if (optIn) {
        final guest = _profiles[_guest] ?? [];
        await _persist({
          ..._profiles,
          _guest: guest.where((item) => item.notice.demo).toList(),
          _profile(uid): _merge(
            _profiles[_profile(uid)] ?? [],
            guest.where((item) => !item.notice.demo),
          ),
        });
      }
      if (!_closed &&
          epoch == _accountEpoch &&
          firebase.currentUser?.uid == uid) {
        _uid = uid;
        _setStatus(NoticeSyncState.pending);
      }
    });
    if (_uid != uid || epoch != _accountEpoch || _closed) return;
    _remote = _collection(uid)
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            if (snapshot.metadata.isFromCache ||
                snapshot.metadata.hasPendingWrites ||
                _uid != uid) {
              return;
            }
            unawaited(
              _pull(uid, snapshot.docs).then(
                (_) {
                  if (status == NoticeSyncState.pending && !_running) {
                    unawaited(sync());
                  }
                },
                onError: (Object _) {
                  if (_uid == uid) _setStatus(NoticeSyncState.pending);
                },
              ),
            );
          },
          onError: (Object _) {
            if (_uid == uid) _setStatus(NoticeSyncState.pending);
          },
        );
    unawaited(sync());
  }

  CollectionReference<Map<String, dynamic>> _collection(String uid) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('notices');

  List<Checklist> _merge(
    Iterable<Checklist> base,
    Iterable<Checklist> incoming,
  ) {
    final records = {for (final item in base) item.id: item};
    for (final item in incoming) {
      records.update(item.id, (old) => old.merge(item), ifAbsent: () => item);
    }
    return records.values.toList();
  }

  Future<void> _pull(
    String uid,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) => _serialize(() async {
    if (_uid != uid || firebase.currentUser?.uid != uid) return;
    final records = _merge(
      items,
      docs.map((doc) => _remoteChecklist(doc.id, doc.data())),
    );
    if (jsonEncode(records) != jsonEncode(items)) {
      await _persist({..._profiles, _profile(uid): records});
    }
  });

  Checklist _remoteChecklist(String id, Map<String, dynamic> data) {
    final item = Checklist.fromJson(data);
    if (data['id'] != id || item.notice.demo) {
      throw const FormatException('Invalid synced checklist.');
    }
    return item;
  }

  Future<void> sync() async {
    final uid = _uid;
    if (uid == null || _closed || firebase.currentUser?.uid != uid) return;
    if (_running) {
      _rerun = true;
      return;
    }
    _running = true;
    _setStatus(NoticeSyncState.syncing);
    try {
      final collection = _collection(uid);
      final server = await collection
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 15));
      await _pull(uid, server.docs);
      final pending = items
          .where((checklist) => !checklist.notice.demo)
          .toList();
      for (final local in pending) {
        if (_uid != uid || firebase.currentUser?.uid != uid) return;
        final ref = collection.doc(local.id);
        final merged = await FirebaseFirestore.instance.runTransaction((
          transaction,
        ) async {
          final snapshot = await transaction.get(ref);
          if (_uid != uid || firebase.currentUser?.uid != uid) {
            throw StateError('Account changed');
          }
          final remote = snapshot.data();
          final value = remote == null
              ? local
              : local.merge(_remoteChecklist(ref.id, remote));
          final payload = value.toJson(includePhoto: false);
          if (remote == null ||
              jsonEncode(value.toJson(includePhoto: false)) !=
                  jsonEncode(
                    _remoteChecklist(
                      ref.id,
                      remote,
                    ).toJson(includePhoto: false),
                  )) {
            transaction.set(ref, payload);
          }
          return value;
        }, timeout: const Duration(seconds: 12));
        await _serialize(() async {
          if (_uid != uid || firebase.currentUser?.uid != uid) return;
          final records = _merge(items, [merged]);
          if (jsonEncode(records) != jsonEncode(items)) {
            await _persist({..._profiles, _profile(uid): records});
          }
        });
      }
      if (_uid == uid && !_rerun) _setStatus(NoticeSyncState.synced);
    } catch (_) {
      if (_uid == uid) {
        _setStatus(NoticeSyncState.pending);
        _retry?.cancel();
        _retry = Timer(const Duration(seconds: 20), () => unawaited(sync()));
      }
    } finally {
      _running = false;
      if (_rerun) {
        _rerun = false;
        unawaited(sync());
      }
    }
  }

  void _setStatus(NoticeSyncState value) {
    status = value;
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _uid = null;
    _retry?.cancel();
    unawaited(_remote?.cancel());
    super.dispose();
  }
}
