import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/watchlist_item.dart';
import 'catalog_db_service.dart';

class StorageService {
  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? 'guest';
  String get _watchlistCacheKey => 'tmdb_watchlist_cache_$_uid';
  String get _pendingActionsKey => 'tmdb_pending_actions_$_uid';

  CollectionReference<Map<String, dynamic>>? get _watchlistCollection {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('watchlist');
  }

  Future<void> clearLocalUserCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_watchlistCacheKey);
    await prefs.remove(_pendingActionsKey);
  }

  Future<List<PendingAction>> getPendingActions() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(_pendingActionsKey);
    if (jsonStr == null) return [];
    try {
      final List<dynamic> decoded = jsonDecode(jsonStr);
      return decoded.map((e) => PendingAction.fromJson(e)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePendingActions(List<PendingAction> actions) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingActionsKey,
      jsonEncode(actions.map((e) => e.toJson()).toList()),
    );
  }

  void _syncQueueInBackground() {
    syncPendingActions().catchError((_) {});
  }

  Future<void> syncPendingActions() async {
    final actions = await getPendingActions();
    if (actions.isEmpty) return;
    final col = _watchlistCollection;
    if (col == null) return;

    final List<PendingAction> failedActions = [];

    for (var action in actions) {
      bool success = false;
      try {
        if (action.type == 'add' && action.item != null) {
          final payload = action.item!.toJson();
          await col
              .doc(action.id)
              .set(payload)
              .timeout(const Duration(seconds: 5));
          success = true;
        } else if (action.type == 'update_status' && action.status != null) {
          await col
              .doc(action.id)
              .set({'status': action.status}, SetOptions(merge: true))
              .timeout(const Duration(seconds: 5));
          success = true;
        } else if (action.type == 'delete') {
          await col
              .doc(action.id)
              .delete()
              .timeout(const Duration(seconds: 5));
          success = true;
        } else if (action.type == 'reorder' && action.orderMap != null) {
          final entries = action.orderMap!.entries.toList();
          for (int i = 0; i < entries.length; i += 400) {
            final end = (i + 400 > entries.length) ? entries.length : i + 400;
            final batch = FirebaseFirestore.instance.batch();
            for (final entry in entries.sublist(i, end)) {
              batch.set(
                col.doc(entry.key),
                {'sort_order': entry.value},
                SetOptions(merge: true),
              );
            }
            await batch.commit().timeout(const Duration(seconds: 8));
          }
          success = true;
        }
      } catch (_) {
        success = false;
      }

      if (!success) {
        failedActions.add(action);
      }
    }

    await savePendingActions(failedActions);
  }

  List<WatchlistItem> _applyActionsAndSort(
    List<WatchlistItem> base,
    List<PendingAction> actions,
  ) {
    final merged = List<WatchlistItem>.from(base);
    for (var action in actions) {
      if (action.type == 'add' && action.item != null) {
        if (!merged.any((e) => e.id == action.item!.id)) {
          merged.add(action.item!);
        }
      } else if (action.type == 'update_status' && action.status != null) {
        final idx = merged.indexWhere((e) => e.id == action.id);
        if (idx != -1) {
          merged[idx] = merged[idx].copyWith(status: action.status);
        }
      } else if (action.type == 'delete') {
        merged.removeWhere((e) => e.id == action.id);
      } else if (action.type == 'reorder' && action.orderMap != null) {
        for (int i = 0; i < merged.length; i++) {
          final newOrder = action.orderMap![merged[i].id];
          if (newOrder != null) {
            merged[i] = merged[i].copyWith(sortOrder: newOrder);
          }
        }
      }
    }

    // Unordered (newly added) items appear at the top (newest first),
    // followed by explicitly ordered items sorted ascending by sortOrder.
    final unordered = merged.where((e) => e.sortOrder == null).toList().reversed.toList();
    final ordered = merged.where((e) => e.sortOrder != null).toList()
      ..sort((a, b) => a.sortOrder!.compareTo(b.sortOrder!));
    return [...unordered, ...ordered];
  }

  // Load local cached watchlist merged with pending actions (extremely fast)
  Future<List<WatchlistItem>> loadWatchlistLocal() async {
    final prefs = await SharedPreferences.getInstance();
    List<WatchlistItem> list = [];
    final cachedStr = prefs.getString(_watchlistCacheKey);
    if (cachedStr != null) {
      try {
        final List<dynamic> decoded = jsonDecode(cachedStr);
        list = decoded.map((item) => WatchlistItem.fromJson(item)).toList();
      } catch (_) {}
    }

    final actions = await getPendingActions();
    return _applyActionsAndSort(list, actions);
  }

  Future<List<WatchlistItem>> loadWatchlist() async {
    final prefs = await SharedPreferences.getInstance();
    List<WatchlistItem> remoteList = [];
    bool fetchedRemote = false;

    final col = _watchlistCollection;
    if (col != null) {
      try {
        final snapshot = await col
            .get()
            .timeout(const Duration(seconds: 5));

        final rawList = snapshot.docs.map((doc) {
          final data = Map<String, dynamic>.from(doc.data());
          data['id'] ??= doc.id;
          return data;
        }).toList();

        remoteList = rawList.map((item) => WatchlistItem.fromJson(item)).toList();
        await prefs.setString(_watchlistCacheKey, jsonEncode(rawList));
        fetchedRemote = true;
      } catch (_) {}
    }

    if (!fetchedRemote) {
      final cachedStr = prefs.getString(_watchlistCacheKey);
      if (cachedStr != null) {
        try {
          final List<dynamic> decoded = jsonDecode(cachedStr);
          remoteList = decoded.map((item) => WatchlistItem.fromJson(item)).toList();
        } catch (_) {}
      }
    }

    final actions = await getPendingActions();
    return _applyActionsAndSort(remoteList, actions);
  }

  Future<void> saveWatchlistOrder(List<WatchlistItem> orderedList) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _watchlistCacheKey,
      jsonEncode(orderedList.map((e) => e.toJson()).toList()),
    );

    final orderMap = <String, int>{
      for (int i = 0; i < orderedList.length; i++) orderedList[i].id: i,
    };

    final actions = await getPendingActions();
    actions.removeWhere((a) => a.type == 'reorder');
    actions.add(PendingAction(type: 'reorder', id: 'order', orderMap: orderMap));
    await savePendingActions(actions);

    _syncQueueInBackground();
  }

  Future<bool> addToWatchlist(WatchlistItem item) async {
    final actions = await getPendingActions();
    actions.add(PendingAction(type: 'add', id: item.id, item: item));
    await savePendingActions(actions);

    _syncQueueInBackground();
    return true;
  }

  Future<bool> toggleItemStatus(WatchlistItem item, String newStatus) async {
    final actions = await getPendingActions();
    final addIdx = actions.indexWhere((e) => e.type == 'add' && e.id == item.id);
    if (addIdx != -1) {
      final updatedItem = actions[addIdx].item!.copyWith(status: newStatus);
      actions[addIdx] = PendingAction(type: 'add', id: item.id, item: updatedItem);
    } else {
      actions.removeWhere((e) => e.type == 'update_status' && e.id == item.id);
      actions.add(PendingAction(type: 'update_status', id: item.id, status: newStatus));
    }
    await savePendingActions(actions);

    _syncQueueInBackground();
    return true;
  }

  Future<bool> deleteItem(String id) async {
    final actions = await getPendingActions();
    final hasAdd = actions.any((e) => e.type == 'add' && e.id == id);
    if (hasAdd) {
      actions.removeWhere((e) => e.id == id);
    } else {
      actions.removeWhere((e) => e.id == id);
      actions.add(PendingAction(type: 'delete', id: id));
    }
    await savePendingActions(actions);

    _syncQueueInBackground();
    return true;
  }

  static const String _trendingCacheKey = 'tmdb_trending_cache';

  Future<List<Map<String, dynamic>>> getCachedTrending() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(_trendingCacheKey);
    if (jsonStr == null) return [];
    try {
      final List<dynamic> decoded = jsonDecode(jsonStr);
      return decoded.map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCachedTrending(List<Map<String, dynamic>> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_trendingCacheKey, jsonEncode(list));
  }

  static const String _trendingTodayCacheKey = 'tmdb_trending_today_cache';

  Future<List<Map<String, dynamic>>> getCachedTrendingToday() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(_trendingTodayCacheKey);
    if (jsonStr == null) return [];
    try {
      final List<dynamic> decoded = jsonDecode(jsonStr);
      return decoded.map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCachedTrendingToday(List<Map<String, dynamic>> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_trendingTodayCacheKey, jsonEncode(list));
  }

  static const String _themeModeKey = 'tmdb_theme_mode';

  Future<String> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeModeKey) ?? 'device';
  }

  Future<void> setThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode);
  }

  // Offline TMDB Details Cache
  Future<Map<String, dynamic>?> getCachedDetails(String mediaType, String tmdbId) async {
    if (mediaType.isEmpty || tmdbId.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString('tmdb_details_${mediaType}_$tmdbId');
    if (jsonStr == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(jsonStr));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedDetails(
    String mediaType,
    String tmdbId,
    Map<String, dynamic> details,
  ) async {
    if (mediaType.isEmpty || tmdbId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tmdb_details_${mediaType}_$tmdbId', jsonEncode(details));
  }

  // Offline TMDB Catalog Cache (backed by SQLite CatalogDbService)
  static const String _offlineCatalogTimestampKey = 'tmdb_offline_catalog_ts';
  static const String _moviePageProgressKey = 'tmdb_catalog_movie_page';
  static const String _tvPageProgressKey = 'tmdb_catalog_tv_page';

  final CatalogDbService _catalogDb = CatalogDbService();

  Future<int> getOfflineCatalogCount() async {
    return _catalogDb.getCount();
  }

  Future<void> mergeIntoOfflineCatalog(
    List<Map<String, dynamic>> items, {
    bool updateTimestamp = false,
  }) async {
    if (items.isEmpty) return;
    await _catalogDb.upsertItems(items);
    if (updateTimestamp) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_offlineCatalogTimestampKey, DateTime.now().millisecondsSinceEpoch);
    }
  }

  Future<Map<String, int>> getCatalogPageProgress() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'movie': prefs.getInt(_moviePageProgressKey) ?? 0,
      'tv': prefs.getInt(_tvPageProgressKey) ?? 0,
    };
  }

  Future<void> saveCatalogPageProgress(int moviePage, int tvPage) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_moviePageProgressKey, moviePage);
    await prefs.setInt(_tvPageProgressKey, tvPage);
  }

  Future<bool> shouldRefreshOfflineCatalog() async {
    final prefs = await SharedPreferences.getInstance();
    final progress = await getCatalogPageProgress();
    if ((progress['movie'] ?? 0) < 500 || (progress['tv'] ?? 0) < 500) {
      return true;
    }
    final ts = prefs.getInt(_offlineCatalogTimestampKey);
    if (ts == null) return true;
    final last = DateTime.fromMillisecondsSinceEpoch(ts);
    return DateTime.now().difference(last).inHours >= 24;
  }

  Future<DateTime?> getOfflineCatalogLastUpdated() async {
    final prefs = await SharedPreferences.getInstance();
    final ts = prefs.getInt(_offlineCatalogTimestampKey);
    if (ts == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ts);
  }

  Future<List<Map<String, dynamic>>> searchOfflineCatalog(String query, {int limit = 20}) async {
    return _catalogDb.search(query, limit: limit);
  }
}

class PendingAction {
  final String type; // "add", "update_status", "delete", "reorder"
  final String id;
  final WatchlistItem? item;
  final String? status;
  final Map<String, int>? orderMap;

  PendingAction({
    required this.type,
    required this.id,
    this.item,
    this.status,
    this.orderMap,
  });

  factory PendingAction.fromJson(Map<String, dynamic> json) {
    Map<String, int>? parsedOrder;
    if (json['order_map'] is Map) {
      parsedOrder = (json['order_map'] as Map).map(
        (k, v) => MapEntry(k.toString(), (v as num).toInt()),
      );
    }
    return PendingAction(
      type: json['type'] ?? '',
      id: json['id'] ?? '',
      item: json['item'] != null ? WatchlistItem.fromJson(json['item']) : null,
      status: json['status'],
      orderMap: parsedOrder,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'id': id,
      if (item != null) 'item': item!.toJson(),
      if (status != null) 'status': status,
      if (orderMap != null) 'order_map': orderMap,
    };
  }
}
