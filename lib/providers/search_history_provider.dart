// lib/providers/search_history_provider.dart
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/twitter_user.dart';

class SearchHistoryNotifier extends StateNotifier<List<String>> {
  SearchHistoryNotifier() : super([]) {
    _loadHistory();
  }

  static const String _key = 'search_history_v1';
  static const int _maxHistoryLength = 20;

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final history = prefs.getStringList(_key) ?? [];
    state = history;
  }

  Future<void> addSearchTerm(String term) async {
    if (term.trim().isEmpty) return;
    final cleanTerm = term.trim();

    // Remove duplicate and move to front
    final currentList = List<String>.from(state);
    currentList.remove(cleanTerm);
    currentList.insert(0, cleanTerm);

    if (currentList.length > _maxHistoryLength) {
      currentList.removeLast();
    }

    state = currentList;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, currentList);
  }

  Future<void> removeSearchTerm(String term) async {
    final currentList = List<String>.from(state);
    currentList.remove(term);
    state = currentList;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, currentList);
  }

  Future<void> clearHistory() async {
    state = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

final searchHistoryProvider =
    StateNotifierProvider<SearchHistoryNotifier, List<String>>((ref) {
      return SearchHistoryNotifier();
    });

class RecentUsersNotifier extends StateNotifier<List<TwitterUser>> {
  RecentUsersNotifier() : super([]) {
    _load();
  }

  static const String _key = 'search_recent_users_v1';
  static const int _maxUsers = 12;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key) ?? const [];
    final users = <TwitterUser>[];
    for (final item in raw) {
      try {
        final map = jsonDecode(item) as Map;
        users.add(TwitterUser.fromJson(Map<String, dynamic>.from(map)));
      } catch (_) {}
    }
    state = users;
  }

  Future<void> addUser(TwitterUser user) async {
    if (user.restId.isEmpty) return;
    final list = List<TwitterUser>.from(state)
      ..removeWhere((u) => u.restId == user.restId)
      ..insert(0, user);
    if (list.length > _maxUsers) {
      list.removeRange(_maxUsers, list.length);
    }
    state = list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _key,
      list.map((u) => jsonEncode(u.toJson())).toList(),
    );
  }

  Future<void> clear() async {
    state = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

final recentUsersProvider =
    StateNotifierProvider<RecentUsersNotifier, List<TwitterUser>>((ref) {
      return RecentUsersNotifier();
    });
