import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/focus_node_model.dart';

/// 设置页删除数据的四种范围模式
enum DeleteDataMode {
  all, // 全部删除
  keepNodes, // 保留节点（删除所有加减记录与版本修订记录）
  keepRevisions, // 保留版本修订记录（仅删除加减/跳过记录）
  keepProgress, // 保留加减数据（仅删除版本修订记录）
}

class RsipEngine extends ChangeNotifier {
  final List<FocusNodeModel> _nodes = [];
  final Set<FocusConnection> _connections = {};
  final List<FocusGroupModel> _groups = [];
  final List<ProgressRecord> _history = [];
  final List<ArchivePresetModel> _archivePresets = [];
  final List<TimelineEventModel> _timelineEvents = [];

  String? _selectedNodeId;
  FocusConnection? _selectedConnection;

  bool _isGroupSelectMode = false;
  final Set<String> _groupSelectedNodeIds = {};

  // 树画布长按多选状态
  final Set<String> _multiSelectedNodeIds = {};

  // 归档选择模式状态
  bool _isArchiveMode = false;
  final Set<String> _archiveSelectedIds = {};
  String? _selectedArchivePresetId;

  // 时间轴回放模式状态
  bool _isTimelineMode = false;
  bool _timelineShowProgressChanges = false;

  int _dayStartHourOffset = 0;
  bool _autoPenalizeMissedYesterday = false;
  String? _lastAutoPenaltyDate;
  HabitScoreConfig _scoreConfig = HabitScoreConfig();

  // 显示方式：0 = 习惯连续性分数，1 = 直接显示加减次数，2 = 连续次数显示
  int _displayMode = 0;

  // WebDAV 配置与同步状态
  String _webdavUrl = '';
  String _webdavUsername = '';
  String _webdavPassword = '';
  String? _webdavLastSyncTime;
  DateTime? _localLastModifiedAt;

  int get dayStartHourOffset => _dayStartHourOffset;
  bool get autoPenalizeMissedYesterday => _autoPenalizeMissedYesterday;
  HabitScoreConfig get scoreConfig => _scoreConfig;
  int get displayMode => _displayMode;

  String get webdavUrl => _webdavUrl;
  String get webdavUsername => _webdavUsername;
  String get webdavPassword => _webdavPassword;
  String? get webdavLastSyncTime => _webdavLastSyncTime;
  bool get isWebDavConfigured => _webdavUrl.trim().isNotEmpty;

  List<FocusNodeModel> get nodes => List.unmodifiable(_nodes);
  Set<FocusConnection> get connections => Set.unmodifiable(_connections);
  List<FocusGroupModel> get groups => List.unmodifiable(_groups);
  List<ProgressRecord> get history => List.unmodifiable(_history.reversed);
  List<ArchivePresetModel> get archivePresets =>
      List.unmodifiable(_archivePresets);
  List<TimelineEventModel> get timelineEvents =>
      List.unmodifiable(_timelineEvents);

  String? get selectedNodeId => _selectedNodeId;
  FocusNodeModel? get selectedNode {
    if (_selectedNodeId == null) return null;
    try {
      return _nodes.firstWhere((n) => n.id == _selectedNodeId);
    } catch (_) {
      return null;
    }
  }

  FocusConnection? get selectedConnection => _selectedConnection;
  bool get isGroupSelectMode => _isGroupSelectMode;
  Set<String> get groupSelectedNodeIds =>
      Set.unmodifiable(_groupSelectedNodeIds);

  Set<String> get multiSelectedNodeIds =>
      Set.unmodifiable(_multiSelectedNodeIds);
  bool get isMultiSelectMode => _multiSelectedNodeIds.isNotEmpty;

  bool get isArchiveMode => _isArchiveMode;
  Set<String> get archiveSelectedIds => Set.unmodifiable(_archiveSelectedIds);
  String? get selectedArchivePresetId => _selectedArchivePresetId;
  ArchivePresetModel? get selectedArchivePreset {
    if (_selectedArchivePresetId == null) return null;
    try {
      return _archivePresets
          .firstWhere((p) => p.id == _selectedArchivePresetId);
    } catch (_) {
      return null;
    }
  }

  bool get isTimelineMode => _isTimelineMode;
  bool get timelineShowProgressChanges => _timelineShowProgressChanges;

  RsipEngine() {
    _loadFromStorage();
  }
  

  // ==========================================
  // 本地持久化 (Storage)
  // ==========================================

  static const String _keyNodes = 'rsip_nodes_data';
  static const String _keyConnections = 'rsip_connections_data';
  static const String _keyGroups = 'rsip_groups_data';
  static const String _keyHistory = 'rsip_history_data';
  static const String _keyArchivePresets = 'rsip_archive_presets_data';
  static const String _keyTimelineEvents = 'rsip_timeline_events_data';
  static const String _keyDayOffset = 'rsip_day_start_hour_offset';
  static const String _keyAutoPenalize = 'rsip_auto_penalize_missed_yesterday';
  static const String _keyLastPenaltyDate = 'rsip_last_auto_penalty_date';
  static const String _keyScoreConfig = 'rsip_habit_score_config';
  static const String _keyDisplayMode = 'rsip_display_mode';

  static const String _keyWebdavUrl = 'rsip_webdav_url';
  static const String _keyWebdavUser = 'rsip_webdav_username';
  static const String _keyWebdavPass = 'rsip_webdav_password';
  static const String _keyWebdavLastSync = 'rsip_webdav_last_sync';
  static const String _keyLocalLastModified = 'rsip_local_last_modified';

  Future<void> _loadFromStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      _dayStartHourOffset = prefs.getInt(_keyDayOffset) ?? 0;
      _autoPenalizeMissedYesterday = prefs.getBool(_keyAutoPenalize) ?? false;
      _lastAutoPenaltyDate = prefs.getString(_keyLastPenaltyDate);
      _displayMode = (prefs.getInt(_keyDisplayMode) ?? 0).clamp(0, 2);

      _webdavUrl = prefs.getString(_keyWebdavUrl) ?? '';
      _webdavUsername = prefs.getString(_keyWebdavUser) ?? '';
      _webdavPassword = prefs.getString(_keyWebdavPass) ?? '';
      _webdavLastSyncTime = prefs.getString(_keyWebdavLastSync);

      final modifiedStr = prefs.getString(_keyLocalLastModified);
      if (modifiedStr != null) {
        _localLastModifiedAt = DateTime.tryParse(modifiedStr);
      }

      final scoreCfgJson = prefs.getString(_keyScoreConfig);
      if (scoreCfgJson != null) {
        _scoreConfig = HabitScoreConfig.fromJson(jsonDecode(scoreCfgJson));
      }

      final nodesJson = prefs.getString(_keyNodes);
      if (nodesJson != null) {
        final List list = jsonDecode(nodesJson);
        _nodes.clear();
        _nodes.addAll(list.map((e) => FocusNodeModel.fromJson(e)));
      }

      final connJson = prefs.getString(_keyConnections);
      if (connJson != null) {
        final List list = jsonDecode(connJson);
        _connections.clear();
        _connections.addAll(list.map((e) => FocusConnection.fromJson(e)));
      }

      final groupsJson = prefs.getString(_keyGroups);
      if (groupsJson != null) {
        final List list = jsonDecode(groupsJson);
        _groups.clear();
        _groups.addAll(list.map((e) => FocusGroupModel.fromJson(e)));
      }

      final historyJson = prefs.getString(_keyHistory);
      if (historyJson != null) {
        final List list = jsonDecode(historyJson);
        _history.clear();
        _history.addAll(list.map((e) => ProgressRecord.fromJson(e)));
      }

      final presetsJson = prefs.getString(_keyArchivePresets);
      if (presetsJson != null) {
        final List list = jsonDecode(presetsJson);
        _archivePresets.clear();
        _archivePresets.addAll(list.map((e) => ArchivePresetModel.fromJson(e)));
      }

      final timelineJson = prefs.getString(_keyTimelineEvents);
      if (timelineJson != null) {
        final List list = jsonDecode(timelineJson);
        _timelineEvents.clear();
        _timelineEvents
            .addAll(list.map((e) => TimelineEventModel.fromJson(e)));
      }

      _backfillMissingTimelineEvents();
      await _applyMissedYesterdayPenaltyIfNeeded(saveAfter: true);

      notifyListeners();
    } catch (e) {
      debugPrint('加载本地存储失败: $e');
    }
  }

  Future<void> _saveToStorage({bool markModified = true}) async {
    try {
      if (markModified) {
        _localLastModifiedAt = DateTime.now();
      }
      final prefs = await SharedPreferences.getInstance();

      await prefs.setString(
        _keyNodes,
        jsonEncode(_nodes.map((n) => n.toJson()).toList()),
      );
      await prefs.setString(
        _keyConnections,
        jsonEncode(_connections.map((c) => c.toJson()).toList()),
      );
      await prefs.setString(
        _keyGroups,
        jsonEncode(_groups.map((g) => g.toJson()).toList()),
      );
      await prefs.setString(
        _keyHistory,
        jsonEncode(_history.map((h) => h.toJson()).toList()),
      );
      await prefs.setString(
        _keyArchivePresets,
        jsonEncode(_archivePresets.map((p) => p.toJson()).toList()),
      );
      await prefs.setString(
        _keyTimelineEvents,
        jsonEncode(_timelineEvents.map((t) => t.toJson()).toList()),
      );
      await prefs.setInt(_keyDayOffset, _dayStartHourOffset);
      await prefs.setBool(_keyAutoPenalize, _autoPenalizeMissedYesterday);
      await prefs.setInt(_keyDisplayMode, _displayMode);
      if (_lastAutoPenaltyDate != null) {
        await prefs.setString(_keyLastPenaltyDate, _lastAutoPenaltyDate!);
      } else {
        await prefs.remove(_keyLastPenaltyDate);
      }
      await prefs.setString(_keyScoreConfig, jsonEncode(_scoreConfig.toJson()));

      await prefs.setString(_keyWebdavUrl, _webdavUrl);
      await prefs.setString(_keyWebdavUser, _webdavUsername);
      await prefs.setString(_keyWebdavPass, _webdavPassword);
      if (_webdavLastSyncTime != null) {
        await prefs.setString(_keyWebdavLastSync, _webdavLastSyncTime!);
      }
      if (_localLastModifiedAt != null) {
        await prefs.setString(
          _keyLocalLastModified,
          _localLastModifiedAt!.toIso8601String(),
        );
      }
    } catch (e) {
      debugPrint('保存到本地存储失败: $e');
    }
  }

  // ==========================================
  // 树画布框选多选管理
  // ==========================================

  void setMultiSelectedNodes(Set<String> ids) {
    _multiSelectedNodeIds
      ..clear()
      ..addAll(ids);
    if (_multiSelectedNodeIds.isNotEmpty) {
      _selectedNodeId = null;
      _selectedConnection = null;
    }
    notifyListeners();
  }

  void toggleNodeInMultiSelect(String id) {
    if (_multiSelectedNodeIds.contains(id)) {
      _multiSelectedNodeIds.remove(id);
    } else {
      _multiSelectedNodeIds.add(id);
      _selectedNodeId = null;
      _selectedConnection = null;
    }
    notifyListeners();
  }

  void clearMultiSelection() {
    if (_multiSelectedNodeIds.isEmpty) return;
    _multiSelectedNodeIds.clear();
    notifyListeners();
  }

  void setNodesPositions(
    Map<String, ({double x, double y})> newPositions, {
    bool save = true,
  }) {
    bool changed = false;
    for (final entry in newPositions.entries) {
      final index = _nodes.indexWhere((n) => n.id == entry.key);
      if (index != -1) {
        _nodes[index].x = entry.value.x;
        _nodes[index].y = entry.value.y;
        changed = true;

        for (int i = _timelineEvents.length - 1; i >= 0; i--) {
          if (_timelineEvents[i].targetId == entry.key &&
              _timelineEvents[i].type == TimelineEventType.nodeCreated) {
            final old = _timelineEvents[i];
            _timelineEvents[i] = TimelineEventModel(
              id: old.id,
              type: old.type,
              time: old.time,
              targetId: old.targetId,
              secondaryId: old.secondaryId,
              title: old.title,
              content: old.content,
              isPrompt: old.isPrompt,
              isArchived: old.isArchived,
              x: entry.value.x,
              y: entry.value.y,
              nodeIds: old.nodeIds,
            );
            break;
          }
        }
      }
    }
    if (changed) {
      notifyListeners();
      if (save) {
        _saveToStorage();
      }
    }
  }

  void deleteNodes(Iterable<String> ids) {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;

    final now = DateTime.now();
    int seq = 0;

    // 先记录关联连线移除事件
    final relatedConns = _connections
        .where((conn) =>
            targetIds.contains(conn.fromId) || targetIds.contains(conn.toId))
        .toList();
    for (final conn in relatedConns) {
      _timelineEvents.add(
        TimelineEventModel(
          id: 'evt_${now.microsecondsSinceEpoch}_c_${seq++}',
          type: TimelineEventType.connectionRemoved,
          time: now,
          targetId: conn.fromId,
          secondaryId: conn.toId,
        ),
      );
    }

    for (final id in targetIds) {
      final targetNode = _nodes.where((n) => n.id == id).firstOrNull;
      if (targetNode != null) {
        _timelineEvents.add(
          TimelineEventModel(
            id: 'evt_${now.microsecondsSinceEpoch}_d_${seq++}',
            type: TimelineEventType.nodeDeleted,
            time: now,
            targetId: id,
            title: targetNode.title,
            content: targetNode.content,
            isPrompt: targetNode.isPrompt,
            x: targetNode.x,
            y: targetNode.y,
          ),
        );
      }
    }

    if (_selectedNodeId != null && targetIds.contains(_selectedNodeId)) {
      _selectedNodeId = null;
    }
    _nodes.removeWhere((node) => targetIds.contains(node.id));
    _connections.removeWhere((conn) =>
        targetIds.contains(conn.fromId) || targetIds.contains(conn.toId));
    if (_selectedConnection != null &&
        (targetIds.contains(_selectedConnection!.fromId) ||
            targetIds.contains(_selectedConnection!.toId))) {
      _selectedConnection = null;
    }
    _history.removeWhere((record) => targetIds.contains(record.nodeId));

    for (final group in _groups) {
      group.nodeIds.removeAll(targetIds);
    }
    _groups.removeWhere((group) => group.nodeIds.isEmpty);

    for (final preset in _archivePresets) {
      preset.archivedNodeIds.removeAll(targetIds);
    }
    _archiveSelectedIds.removeAll(targetIds);
    _multiSelectedNodeIds.removeAll(targetIds);

    notifyListeners();
    _saveToStorage();
  }

  // ==========================================
  // 时间轴演化事件：兼容补全、播放控制与历史打分推演
  // ==========================================

  void toggleTimelineMode([bool? enabled]) {
    final next = enabled ?? !_isTimelineMode;
    if (_isTimelineMode == next) return;
    _isTimelineMode = next;
    if (next) {
      _selectedNodeId = null;
      _selectedConnection = null;
      _isGroupSelectMode = false;
      _groupSelectedNodeIds.clear();
      _multiSelectedNodeIds.clear();
      _backfillMissingTimelineEvents();
    }
    notifyListeners();
  }

  void setTimelineShowProgressChanges(bool show) {
    if (_timelineShowProgressChanges == show) return;
    _timelineShowProgressChanges = show;
    notifyListeners();
  }

  void _backfillMissingTimelineEvents() {
    final recordedCreatedNodeIds = _timelineEvents
        .where((e) => e.type == TimelineEventType.nodeCreated)
        .map((e) => e.targetId)
        .toSet();

    for (final node in _nodes) {
      if (!recordedCreatedNodeIds.contains(node.id)) {
        final edits = _history
            .where((r) => r.isEdit && r.nodeId == node.id)
            .toList()
          ..sort((a, b) => a.time.compareTo(b.time));

        final initTitle =
            edits.isNotEmpty ? (edits.first.oldTitle ?? node.title) : node.title;
        final initContent = edits.isNotEmpty
            ? (edits.first.oldContent ?? node.content)
            : node.content;

        _timelineEvents.add(
          TimelineEventModel(
            id: 'init_node_${node.id}',
            type: TimelineEventType.nodeCreated,
            time: node.createdAt,
            targetId: node.id,
            title: initTitle,
            content: initContent,
            isPrompt: node.isPrompt,
            isArchived: node.isArchived,
            x: node.x,
            y: node.y,
          ),
        );

        for (final edit in edits) {
          final editEventId = 'init_edit_${edit.id}';
          if (!_timelineEvents.any((e) => e.id == editEventId)) {
            _timelineEvents.add(
              TimelineEventModel(
                id: editEventId,
                type: TimelineEventType.nodeUpdated,
                time: edit.time,
                targetId: node.id,
                title: edit.newTitle ?? node.title,
                content: edit.newContent ?? node.content,
              ),
            );
          }
        }
      }
    }

    final recordedGroupIds = _timelineEvents
        .where((e) => e.type == TimelineEventType.groupAdded)
        .map((e) => e.targetId)
        .toSet();

    for (final group in _groups) {
      if (!recordedGroupIds.contains(group.id)) {
        _timelineEvents.add(
          TimelineEventModel(
            id: 'init_group_${group.id}',
            type: TimelineEventType.groupAdded,
            time: group.createdAt,
            targetId: group.id,
            title: group.title,
            nodeIds: group.nodeIds.toList(),
          ),
        );
      }
    }

    final recordedConnPairs = <String>{};
    for (final e in _timelineEvents) {
      if (e.type == TimelineEventType.connectionAdded &&
          e.secondaryId != null) {
        recordedConnPairs.add('${e.targetId}|${e.secondaryId}');
        recordedConnPairs.add('${e.secondaryId}|${e.targetId}');
      }
    }

    for (final conn in _connections) {
      final key = '${conn.fromId}|${conn.toId}';
      if (!recordedConnPairs.contains(key)) {
        final fromNode = _nodes.where((n) => n.id == conn.fromId).firstOrNull;
        final toNode = _nodes.where((n) => n.id == conn.toId).firstOrNull;
        final fromGroup = _groups.where((g) => g.id == conn.fromId).firstOrNull;
        final toGroup = _groups.where((g) => g.id == conn.toId).firstOrNull;

        final t1 = fromNode?.createdAt ?? fromGroup?.createdAt ?? DateTime.now();
        final t2 = toNode?.createdAt ?? toGroup?.createdAt ?? DateTime.now();
        final connTime = t1.isAfter(t2) ? t1 : t2;

        _timelineEvents.add(
          TimelineEventModel(
            id: 'init_conn_${conn.fromId}_${conn.toId}',
            type: TimelineEventType.connectionAdded,
            time: connTime,
            targetId: conn.fromId,
            secondaryId: conn.toId,
          ),
        );
      }
    }
  }

  List<TimelineEventModel> buildOrderedTimelineEvents({
    required bool includeProgressChanges,
  }) {
    final List<TimelineEventModel> combined = List.from(_timelineEvents);

    if (includeProgressChanges) {
      for (final r in _history) {
        if (!r.isEdit && (r.delta != 0 || r.isSkip)) {
          combined.add(
            TimelineEventModel(
              id: 'hist_${r.id}',
              type: TimelineEventType.progressChanged,
              time: r.time,
              targetId: r.nodeId,
              title: r.nodeTitle,
              delta: r.delta,
              isSkip: r.isSkip,
              note: r.note,
            ),
          );
        }
      }
    }

    combined.sort((a, b) {
      final cmp = a.time.compareTo(b.time);
      if (cmp != 0) return cmp;
      return _eventPriority(a.type).compareTo(_eventPriority(b.type));
    });

    return combined;
  }

  int _eventPriority(TimelineEventType type) {
    switch (type) {
      case TimelineEventType.nodeCreated:
        return 0;
      case TimelineEventType.groupAdded:
        return 1;
      case TimelineEventType.connectionAdded:
        return 2;
      case TimelineEventType.nodeUpdated:
        return 3;
      case TimelineEventType.progressChanged:
        return 4;
      case TimelineEventType.connectionRemoved:
        return 5;
      case TimelineEventType.groupRemoved:
        return 6;
      case TimelineEventType.nodeDeleted:
        return 7;
    }
  }

  /// 计算指定历史记录子集与参考日期下的习惯连续性得分（跳过日不影响连续性）
  NodeScoreResult computeNodeScoreFromRecords({
    required String nodeId,
    required DateTime createdAt,
    required List<ProgressRecord> recordsUpToNow,
    required DateTime referenceTime,
  }) {
    final refDate = getEffectiveDate(referenceTime);
    final nodeRecords = recordsUpToNow
        .where((r) => !r.isEdit && r.nodeId == nodeId && (r.delta != 0 || r.isSkip))
        .toList();

    final Map<DateTime, int> dailyNetDelta = {};
    final Set<DateTime> dailySkipDates = {};
    DateTime? earliestRecordDate;

    for (final r in nodeRecords) {
      final d = getEffectiveDate(r.time);
      if (r.isSkip) {
        dailySkipDates.add(d);
      } else {
        dailyNetDelta[d] = (dailyNetDelta[d] ?? 0) + r.delta;
      }
      if (earliestRecordDate == null || d.isBefore(earliestRecordDate)) {
        earliestRecordDate = d;
      }
    }

    final createdDate = getEffectiveDate(createdAt);
    DateTime startDate = createdDate;
    if (earliestRecordDate != null && earliestRecordDate.isBefore(startDate)) {
      startDate = earliestRecordDate;
    }

    if (nodeRecords.isEmpty && !startDate.isBefore(refDate)) {
      return const NodeScoreResult();
    }

    double energy = 0.0;
    int streak = 0;
    int maxStreak = 0;
    int lastBrokenStreak = 0;
    bool justBroke = false;
    final List<int> windowEvents = [];

    for (DateTime d = startDate;
        !d.isAfter(refDate);
        d = DateTime(d.year, d.month, d.day + 1)) {
      final hasDeltaOnDay = dailyNetDelta.containsKey(d);
      final hasSkipOnDay = dailySkipDates.contains(d);
      final isRefDay = _isSameDay(d, refDate);

      if (isRefDay && !hasDeltaOnDay && !hasSkipOnDay) {
        break;
      }

      if (hasDeltaOnDay) {
        final net = dailyNetDelta[d]!;
        if (net > 0) {
          streak += 1;
          if (streak > maxStreak) maxStreak = streak;
          energy += 1.0;
          justBroke = false;
          windowEvents.add(1);
        } else {
          lastBrokenStreak = streak;
          streak = 0;
          final gamma = math.max(
            _scoreConfig.gammaMin,
            _scoreConfig.gammaBase - (_scoreConfig.kDrop * lastBrokenStreak),
          );
          energy = energy * gamma;
          justBroke = true;
          windowEvents.add(0);
        }
      } else if (hasSkipOnDay) {
        // 跳过日：保持当前 streak 与 energy 不变，既不断签也不虚增天数
        continue;
      } else {
        lastBrokenStreak = streak;
        streak = 0;
        final gamma = math.max(
          _scoreConfig.gammaMin,
          _scoreConfig.gammaBase - (_scoreConfig.kDrop * lastBrokenStreak),
        );
        energy = energy * gamma;
        justBroke = true;
        windowEvents.add(0);
      }
    }

    if (windowEvents.isEmpty) {
      return NodeScoreResult(streak: streak, maxStreak: maxStreak);
    }

    final int wLimit = _scoreConfig.windowSize.clamp(1, 1000);
    final List<int> recentWindow = windowEvents.length > wLimit
        ? windowEvents.sublist(windowEvents.length - wLimit)
        : windowEvents;

    final int nW = recentWindow.length;

    final double tau = _scoreConfig.tau <= 0.1 ? 14.0 : _scoreConfig.tau;
    final double rVal = (1.0 - math.exp(-energy / tau)).clamp(0.0, 1.0);

    double sumPow = 0.0;
    int currentRun = 0;
    final double p = _scoreConfig.powerP;
    for (final x in recentWindow) {
      if (x == 1) {
        currentRun += 1;
      } else {
        if (currentRun > 0) {
          sumPow += math.pow(currentRun, p).toDouble();
          currentRun = 0;
        }
      }
    }
    if (currentRun > 0) {
      sumPow += math.pow(currentRun, p).toDouble();
    }

    final double denom = math.pow(nW + _scoreConfig.coldStartK, p).toDouble();
    final double hVal = denom > 0 ? (sumPow / denom).clamp(0.0, 1.0) : 0.0;

    final double totalScore = (100.0 *
            (_scoreConfig.weightR * rVal + _scoreConfig.weightH * hVal))
        .clamp(0.0, 100.0);

    return NodeScoreResult(
      score: totalScore,
      energy: energy,
      streak: streak,
      maxStreak: maxStreak,
      lastBrokenStreak: lastBrokenStreak,
      rValue: rVal,
      hValue: hVal,
      justBrokeStreak: justBroke,
    );
  }

  // ==========================================
  // WebDAV 配置、连通性测试与全量双向同步
  // ==========================================

  Future<void> saveWebDavConfig({
    required String url,
    required String username,
    required String password,
  }) async {
    _webdavUrl = url.trim();
    _webdavUsername = username.trim();
    _webdavPassword = password;
    notifyListeners();
    await _saveToStorage(markModified: false);
  }

  ({Uri dirUri, Uri fileUri})? _resolveWebDavUris(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        !parsed.hasScheme ||
        (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      return null;
    }

    if (trimmed.toLowerCase().endsWith('.json')) {
      final lastSlash = trimmed.lastIndexOf('/');
      final dirStr = trimmed.substring(0, lastSlash + 1);
      return (dirUri: Uri.parse(dirStr), fileUri: parsed);
    } else {
      final dirStr = trimmed.endsWith('/') ? trimmed : '$trimmed/';
      return (
        dirUri: Uri.parse(dirStr),
        fileUri: Uri.parse('${dirStr}rsip_backup.json'),
      );
    }
  }

  String _buildBasicAuthHeader(String user, String pass) {
    final token = base64Encode(utf8.encode('$user:$pass'));
    return 'Basic $token';
  }

  String _formatSyncTimestamp(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<({bool success, String message})> testWebDavConnection({
    String? url,
    String? username,
    String? password,
  }) async {
    final targetUrl = (url ?? _webdavUrl).trim();
    final targetUser = (username ?? _webdavUsername).trim();
    final targetPass = password ?? _webdavPassword;

    final uris = _resolveWebDavUris(targetUrl);
    if (uris == null) {
      return (
        success: false,
        message: '请输入有效的 HTTP/HTTPS WebDAV 地址',
      );
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl('PROPFIND', uris.dirUri);
      if (targetUser.isNotEmpty || targetPass.isNotEmpty) {
        req.headers.set(
          HttpHeaders.authorizationHeader,
          _buildBasicAuthHeader(targetUser, targetPass),
        );
      }
      req.headers.set('Depth', '0');

      final res = await req.close().timeout(const Duration(seconds: 12));
      await res.drain<void>();

      if (res.statusCode == 200 || res.statusCode == 207) {
        return (success: true, message: '连接成功，WebDAV 目录可正常读写');
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        return (
          success: false,
          message: '认证失败 (HTTP ${res.statusCode})，请检查账号或应用专用密码',
        );
      } else if (res.statusCode == 404) {
        final segments =
            uris.dirUri.pathSegments.where((s) => s.isNotEmpty).toList();
        if (segments.length > 1) {
          final parentSegments = segments.sublist(0, segments.length - 1);
          final parentUri = uris.dirUri.replace(
            path: '/${parentSegments.join('/')}/',
          );
          final parentReq = await client.openUrl('PROPFIND', parentUri);
          if (targetUser.isNotEmpty || targetPass.isNotEmpty) {
            parentReq.headers.set(
              HttpHeaders.authorizationHeader,
              _buildBasicAuthHeader(targetUser, targetPass),
            );
          }
          parentReq.headers.set('Depth', '0');
          final parentRes =
              await parentReq.close().timeout(const Duration(seconds: 10));
          await parentRes.drain<void>();

          if (parentRes.statusCode == 200 || parentRes.statusCode == 207) {
            return (
              success: true,
              message: '认证成功，目标子目录尚不存在（上传时将自动创建）',
            );
          } else if (parentRes.statusCode == 401 ||
              parentRes.statusCode == 403) {
            return (
              success: false,
              message: '认证失败 (HTTP ${parentRes.statusCode})，请检查账号或密码',
            );
          }
        }
        return (
          success: false,
          message: '目标路径不存在 (HTTP 404)，请检查服务器路径是否正确',
        );
      } else if (res.statusCode == 405) {
        return (
          success: false,
          message: '当前地址不支持 WebDAV 协议 (HTTP 405)',
        );
      } else {
        return (
          success: false,
          message: '服务器返回异常状态码: HTTP ${res.statusCode}',
        );
      }
    } on SocketException {
      return (success: false, message: '无法连接到服务器，请检查网络或服务器地址');
    } on HandshakeException {
      return (success: false, message: 'SSL/TLS 安全证书握手失败');
    } on TimeoutException {
      return (success: false, message: '连接超时，请检查网络或服务器响应');
    } catch (e) {
      return (success: false, message: '连接异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  String exportFullBackupJson({DateTime? exportedAt}) {
    final timestamp = exportedAt ?? DateTime.now();
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'exportedAt': timestamp.toIso8601String(),
      'settings': {
        'dayStartHourOffset': _dayStartHourOffset,
        'autoPenalizeMissedYesterday': _autoPenalizeMissedYesterday,
        'lastAutoPenaltyDate': _lastAutoPenaltyDate,
        'displayMode': _displayMode,
        'scoreConfig': _scoreConfig.toJson(),
      },
      'data': {
        'nodes': _nodes.map((n) => n.toJson()).toList(),
        'connections': _connections.map((c) => c.toJson()).toList(),
        'groups': _groups.map((g) => g.toJson()).toList(),
        'history': _history.map((h) => h.toJson()).toList(),
        'archivePresets': _archivePresets.map((p) => p.toJson()).toList(),
        'timelineEvents': _timelineEvents.map((t) => t.toJson()).toList(),
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<({bool success, String message})> uploadToWebDav() async {
    final uris = _resolveWebDavUris(_webdavUrl);
    if (uris == null) {
      return (success: false, message: '请先在设置中配置有效的 WebDAV 地址');
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      try {
        final mkcolReq = await client.openUrl('MKCOL', uris.dirUri);
        if (_webdavUsername.isNotEmpty || _webdavPassword.isNotEmpty) {
          mkcolReq.headers.set(
            HttpHeaders.authorizationHeader,
            _buildBasicAuthHeader(_webdavUsername, _webdavPassword),
          );
        }
        final mkcolRes =
            await mkcolReq.close().timeout(const Duration(seconds: 10));
        await mkcolRes.drain<void>();
        if (mkcolRes.statusCode == 401 || mkcolRes.statusCode == 403) {
          return (
            success: false,
            message: '认证失败 (HTTP ${mkcolRes.statusCode})，请检查账号或密码',
          );
        }
      } catch (_) {}

      final now = DateTime.now();
      final jsonBytes = utf8.encode(exportFullBackupJson(exportedAt: now));
      final putReq = await client.putUrl(uris.fileUri);
      if (_webdavUsername.isNotEmpty || _webdavPassword.isNotEmpty) {
        putReq.headers.set(
          HttpHeaders.authorizationHeader,
          _buildBasicAuthHeader(_webdavUsername, _webdavPassword),
        );
      }
      putReq.headers.contentType =
          ContentType('application', 'json', charset: 'utf-8');
      putReq.headers.contentLength = jsonBytes.length;
      putReq.add(jsonBytes);

      final putRes = await putReq.close().timeout(const Duration(seconds: 15));
      await putRes.drain<void>();

      if (putRes.statusCode >= 200 && putRes.statusCode < 300) {
        _localLastModifiedAt = now;
        _webdavLastSyncTime = _formatSyncTimestamp(now);
        notifyListeners();
        await _saveToStorage(markModified: false);
        return (success: true, message: '上传成功，全部数据与设置已同步至云端');
      } else if (putRes.statusCode == 401 || putRes.statusCode == 403) {
        return (
          success: false,
          message: '上传被拒绝 (HTTP ${putRes.statusCode})，请检查写入权限与密码',
        );
      } else {
        return (
          success: false,
          message: '上传失败: HTTP ${putRes.statusCode}',
        );
      }
    } on SocketException {
      return (success: false, message: '网络连接失败，无法上传至服务器');
    } on TimeoutException {
      return (success: false, message: '上传超时，请稍后重试');
    } catch (e) {
      return (success: false, message: '上传异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  Future<({bool success, String message})> downloadFromWebDav() async {
    final uris = _resolveWebDavUris(_webdavUrl);
    if (uris == null) {
      return (success: false, message: '请先在设置中配置有效的 WebDAV 地址');
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final getReq = await client.getUrl(uris.fileUri);
      if (_webdavUsername.isNotEmpty || _webdavPassword.isNotEmpty) {
        getReq.headers.set(
          HttpHeaders.authorizationHeader,
          _buildBasicAuthHeader(_webdavUsername, _webdavPassword),
        );
      }

      final getRes = await getReq.close().timeout(const Duration(seconds: 15));
      if (getRes.statusCode == 404) {
        await getRes.drain<void>();
        return (success: false, message: '云端尚无备份文件 (rsip_backup.json)');
      } else if (getRes.statusCode == 401 || getRes.statusCode == 403) {
        await getRes.drain<void>();
        return (
          success: false,
          message: '认证失败 (HTTP ${getRes.statusCode})，请检查账号或密码',
        );
      } else if (getRes.statusCode < 200 || getRes.statusCode >= 300) {
        await getRes.drain<void>();
        return (success: false, message: '下载失败: HTTP ${getRes.statusCode}');
      }

      final rawBody = await utf8.decoder.bind(getRes).join();
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        return (success: false, message: '云端备份文件格式无效');
      }

      final applyError = _applyCloudBackupMap(decoded);
      if (applyError != null) {
        return (success: false, message: applyError);
      }

      notifyListeners();
      await _saveToStorage(markModified: false);

      return (success: true, message: '拉取成功，已同步恢复全部数据与设置参数');
    } on FormatException {
      return (success: false, message: '云端 JSON 文件解析失败，数据可能已损坏');
    } on SocketException {
      return (success: false, message: '网络连接失败，无法从服务器下载');
    } on TimeoutException {
      return (success: false, message: '下载超时，请稍后重试');
    } catch (e) {
      return (success: false, message: '拉取异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  Future<({bool success, String message})> syncWithWebDav() async {
    final uris = _resolveWebDavUris(_webdavUrl);
    if (uris == null) {
      return (
        success: false,
        message: '请先在「设置 - WebDAV 云同步」中配置服务器地址',
      );
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final getReq = await client.getUrl(uris.fileUri);
      if (_webdavUsername.isNotEmpty || _webdavPassword.isNotEmpty) {
        getReq.headers.set(
          HttpHeaders.authorizationHeader,
          _buildBasicAuthHeader(_webdavUsername, _webdavPassword),
        );
      }

      final getRes = await getReq.close().timeout(const Duration(seconds: 12));

      if (getRes.statusCode == 404) {
        await getRes.drain<void>();
        client.close(force: true);
        return await uploadToWebDav();
      } else if (getRes.statusCode == 401 || getRes.statusCode == 403) {
        await getRes.drain<void>();
        return (
          success: false,
          message: 'WebDAV 认证失败 (HTTP ${getRes.statusCode})，请检查配置',
        );
      } else if (getRes.statusCode < 200 || getRes.statusCode >= 300) {
        await getRes.drain<void>();
        return (success: false, message: '同步失败: HTTP ${getRes.statusCode}');
      }

      final rawBody = await utf8.decoder.bind(getRes).join();
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        return (success: false, message: '云端备份文件格式无效');
      }

      final cloudExportedAt = decoded['exportedAt'] is String
          ? DateTime.tryParse(decoded['exportedAt'] as String)
          : null;

      final isLocalEmpty = _nodes.isEmpty && _history.isEmpty;

      if (isLocalEmpty ||
          (cloudExportedAt != null &&
              (_localLastModifiedAt == null ||
                  cloudExportedAt.isAfter(
                    _localLastModifiedAt!.add(const Duration(seconds: 1)),
                  )))) {
        final applyError = _applyCloudBackupMap(decoded);
        if (applyError != null) {
          return (success: false, message: applyError);
        }
        notifyListeners();
        await _saveToStorage(markModified: false);
        return (success: true, message: '同步完成：已从云端拉取最新数据');
      }

      if (cloudExportedAt != null &&
          _localLastModifiedAt != null &&
          _localLastModifiedAt!.difference(cloudExportedAt).inSeconds.abs() <=
              1) {
        _webdavLastSyncTime = _formatSyncTimestamp(DateTime.now());
        notifyListeners();
        await _saveToStorage(markModified: false);
        return (success: true, message: '同步完成：当前已是最新状态');
      }

      client.close(force: true);
      return await uploadToWebDav();
    } on FormatException {
      return (success: false, message: '云端数据格式解析失败');
    } on SocketException {
      return (success: false, message: '网络连接失败，无法同步至 WebDAV');
    } on TimeoutException {
      return (success: false, message: '同步超时，请稍后重试');
    } catch (e) {
      return (success: false, message: '同步异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  String? _applyCloudBackupMap(Map<String, dynamic> decoded) {
    final dataMap = decoded['data'];
    if (dataMap is! Map<String, dynamic>) {
      return '云端备份缺少核心数据节点';
    }

    final settingsMap = decoded['settings'];
    if (settingsMap is Map<String, dynamic>) {
      _dayStartHourOffset =
          ((settingsMap['dayStartHourOffset'] as num?)?.toInt() ?? 0)
              .clamp(0, 12);
      _autoPenalizeMissedYesterday =
          settingsMap['autoPenalizeMissedYesterday'] as bool? ?? false;
      _lastAutoPenaltyDate = settingsMap['lastAutoPenaltyDate'] as String?;
      _displayMode =
          ((settingsMap['displayMode'] as num?)?.toInt() ?? 0).clamp(0, 2);

      if (settingsMap['scoreConfig'] is Map<String, dynamic>) {
        _scoreConfig = HabitScoreConfig.fromJson(
          settingsMap['scoreConfig'] as Map<String, dynamic>,
        );
      }
    }

    final nodesList = (dataMap['nodes'] as List<dynamic>?) ?? [];
    final connList = (dataMap['connections'] as List<dynamic>?) ?? [];
    final groupsList = (dataMap['groups'] as List<dynamic>?) ?? [];
    final historyList = (dataMap['history'] as List<dynamic>?) ?? [];
    final presetsList = (dataMap['archivePresets'] as List<dynamic>?) ?? [];
    final timelineList = (dataMap['timelineEvents'] as List<dynamic>?) ?? [];

    _nodes
      ..clear()
      ..addAll(
        nodesList.map((e) => FocusNodeModel.fromJson(e as Map<String, dynamic>)),
      );
    _connections
      ..clear()
      ..addAll(
        connList.map((e) => FocusConnection.fromJson(e as Map<String, dynamic>)),
      );
    _groups
      ..clear()
      ..addAll(
        groupsList.map((e) => FocusGroupModel.fromJson(e as Map<String, dynamic>)),
      );
    _history
      ..clear()
      ..addAll(
        historyList.map((e) => ProgressRecord.fromJson(e as Map<String, dynamic>)),
      );
    _archivePresets
      ..clear()
      ..addAll(
        presetsList
            .map((e) => ArchivePresetModel.fromJson(e as Map<String, dynamic>)),
      );
    _timelineEvents
      ..clear()
      ..addAll(
        timelineList
            .map((e) => TimelineEventModel.fromJson(e as Map<String, dynamic>)),
      );

    _backfillMissingTimelineEvents();

    _selectedNodeId = null;
    _selectedConnection = null;
    _isGroupSelectMode = false;
    _groupSelectedNodeIds.clear();
    _multiSelectedNodeIds.clear();
    _isArchiveMode = false;
    _archiveSelectedIds.clear();
    _selectedArchivePresetId = null;
    _isTimelineMode = false;

    final cloudExportedAt = decoded['exportedAt'] is String
        ? DateTime.tryParse(decoded['exportedAt'] as String)
        : null;
    _localLastModifiedAt = cloudExportedAt ?? DateTime.now();
    _webdavLastSyncTime = _formatSyncTimestamp(DateTime.now());
    return null;
  }

  // ==========================================
  // 显示方式切换 (0: 分数, 1: 加减次数, 2: 连续次数)
  // ==========================================

  void setDisplayMode(int mode) {
    final normalized = mode.clamp(0, 2);
    if (_displayMode == normalized) return;
    _displayMode = normalized;
    notifyListeners();
    _saveToStorage();
  }

  int getNodeConsecutiveCount(String nodeId) {
    final nodeRecords = <MapEntry<int, ProgressRecord>>[];
    for (int i = 0; i < _history.length; i++) {
      final r = _history[i];
      if (!r.isEdit && !r.isSkip && r.nodeId == nodeId && r.delta != 0) {
        nodeRecords.add(MapEntry(i, r));
      }
    }
    if (nodeRecords.isEmpty) return 0;

    nodeRecords.sort((a, b) {
      final cmp = a.value.time.compareTo(b.value.time);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });

    int consecutive = 0;
    for (int i = nodeRecords.length - 1; i >= 0; i--) {
      if (nodeRecords[i].value.delta > 0) {
        consecutive++;
      } else {
        break;
      }
    }
    return consecutive;
  }

  /// 计算单个节点历史最长连续正向打钩次数（跳过记录不影响连续性）
  int getNodeMaxConsecutiveCount(String nodeId) {
    final nodeRecords = <MapEntry<int, ProgressRecord>>[];
    for (int i = 0; i < _history.length; i++) {
      final r = _history[i];
      if (!r.isEdit && !r.isSkip && r.nodeId == nodeId && r.delta != 0) {
        nodeRecords.add(MapEntry(i, r));
      }
    }
    if (nodeRecords.isEmpty) return 0;

    nodeRecords.sort((a, b) {
      final cmp = a.value.time.compareTo(b.value.time);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });

    int maxRun = 0;
    int currentRun = 0;
    for (final entry in nodeRecords) {
      if (entry.value.delta > 0) {
        currentRun++;
        if (currentRun > maxRun) maxRun = currentRun;
      } else {
        currentRun = 0;
      }
    }
    return maxRun;
  }

  /// 全局连续天数统计（当日有正向打卡则 +1；仅包含跳过记录的日期透传冻结，不影响连续性）
  ({int currentStreak, int maxStreak}) getGlobalStreakStats() {
    final actionRecords = _history
        .where((r) => !r.isEdit && (r.delta != 0 || r.isSkip))
        .toList();
    if (actionRecords.isEmpty) {
      return (currentStreak: 0, maxStreak: 0);
    }

    final Set<DateTime> positiveDays = {};
    final Set<DateTime> negativeDays = {};
    final Set<DateTime> skipDays = {};
    DateTime? earliestDate;

    for (final r in actionRecords) {
      final d = getEffectiveDate(r.time);
      if (earliestDate == null || d.isBefore(earliestDate)) {
        earliestDate = d;
      }
      if (r.isSkip) {
        skipDays.add(d);
      } else if (r.delta > 0) {
        positiveDays.add(d);
      } else if (r.delta < 0) {
        negativeDays.add(d);
      }
    }

    if (earliestDate == null || positiveDays.isEmpty) {
      return (currentStreak: 0, maxStreak: 0);
    }

    final today = getEffectiveDate(DateTime.now());
    int currentStreak = 0;
    int maxStreak = 0;

    for (DateTime d = earliestDate;
        !d.isAfter(today);
        d = DateTime(d.year, d.month, d.day + 1)) {
      final hasPos = positiveDays.contains(d);
      final hasNeg = negativeDays.contains(d);
      final hasSkip = skipDays.contains(d);
      final isToday = _isSameDay(d, today);

      if (isToday && !hasPos && !hasNeg && !hasSkip) {
        break;
      }

      if (hasPos) {
        currentStreak++;
        if (currentStreak > maxStreak) maxStreak = currentStreak;
      } else if (hasSkip && !hasNeg) {
        // 仅跳过日：不中断也不额外增加连续天数
        continue;
      } else {
        currentStreak = 0;
      }
    }

    return (currentStreak: currentStreak, maxStreak: maxStreak);
  }

  // ==========================================
  // 前一天未完成自动标记为减
  // ==========================================

  Future<void> setAutoPenalizeMissedYesterday(bool enabled) async {
    _autoPenalizeMissedYesterday = enabled;
    if (enabled) {
      await _applyMissedYesterdayPenaltyIfNeeded(saveAfter: false);
    }
    notifyListeners();
    await _saveToStorage();
  }

  Future<void> _applyMissedYesterdayPenaltyIfNeeded({bool saveAfter = true}) async {
    if (!_autoPenalizeMissedYesterday) return;

    final today = getEffectiveDate(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final yesterdayStr = formatRecordDate(yesterday);

    if (_lastAutoPenaltyDate == yesterdayStr) return;

    bool hasAddedRecord = false;
    final yesterdayTimestamp =
        DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 59);

    for (final node in _nodes) {
      if (node.isPrompt || node.isArchived) continue;

      final createdDate = getEffectiveDate(node.createdAt);
      if (createdDate.isAfter(yesterday)) continue;

      final hasAnyActionYesterday = _history.any((r) =>
          !r.isEdit &&
          r.nodeId == node.id &&
          (r.delta != 0 || r.isSkip) &&
          _isSameDay(getEffectiveDate(r.time), yesterday));

      if (!hasAnyActionYesterday) {
        node.progress -= 1;
        node.decreaseCount += 1;
        _history.add(
          ProgressRecord(
            id: '${DateTime.now().microsecondsSinceEpoch}_${node.id}',
            nodeId: node.id,
            nodeTitle: node.title,
            delta: -1,
            resultProgress: node.progress,
            note: '前一天未完成自动标记',
            time: yesterdayTimestamp,
          ),
        );
        hasAddedRecord = true;
      }
    }

    _lastAutoPenaltyDate = yesterdayStr;
    if (saveAfter && hasAddedRecord) {
      await _saveToStorage();
    }
  }

  // ==========================================
  // 习惯连续性打分算法 (0 ~ 100 分)
  // ==========================================

  void updateScoreConfig(HabitScoreConfig newConfig) {
    _scoreConfig = newConfig;
    notifyListeners();
    _saveToStorage();
  }

  void resetScoreConfigToDefault() {
    _scoreConfig = HabitScoreConfig();
    notifyListeners();
    _saveToStorage();
  }

  NodeScoreResult getNodeScore(String nodeId) {
    final nodeIndex = _nodes.indexWhere((n) => n.id == nodeId);
    if (nodeIndex == -1) return const NodeScoreResult();
    final node = _nodes[nodeIndex];
    if (node.isPrompt) return const NodeScoreResult();

    return computeNodeScoreFromRecords(
      nodeId: nodeId,
      createdAt: node.createdAt,
      recordsUpToNow: _history,
      referenceTime: DateTime.now(),
    );
  }

 // ==========================================
  // 分类多选删除数据
  // ==========================================

  Future<void> clearDataBySelection({
    required bool deleteNodes,
    required bool deleteRevisions,
    required bool deleteProgress,
  }) async {
    if (!deleteNodes && !deleteRevisions && !deleteProgress) return;

    if (deleteNodes) {
      _nodes.clear();
      _connections.clear();
      _groups.clear();
      _history.clear();
      _archivePresets.clear();
      _timelineEvents.clear();
      _lastAutoPenaltyDate = null;
      _selectedNodeId = null;
      _selectedConnection = null;
      _isGroupSelectMode = false;
      _groupSelectedNodeIds.clear();
      _multiSelectedNodeIds.clear();
      _isArchiveMode = false;
      _archiveSelectedIds.clear();
      _selectedArchivePresetId = null;
      _isTimelineMode = false;
    } else {
      if (deleteProgress) {
        _history.removeWhere((r) => !r.isEdit);
        _lastAutoPenaltyDate = null;
        for (final node in _nodes) {
          node.progress = 0;
          node.increaseCount = 0;
          node.decreaseCount = 0;
          node.latestNote = null;
          for (final attr in node.numericAttributes) {
            attr.totalValue = 0.0;
            attr.count = 0;
          }
        }
      }

      if (deleteRevisions) {
        _history.removeWhere((r) => r.isEdit);
        for (final node in _nodes) {
          node.version = 1;
          if (!deleteProgress) {
            _recalculateNodeStats(node.id);
          }
        }
        _timelineEvents.removeWhere((e) =>
            e.type == TimelineEventType.nodeUpdated ||
            e.type == TimelineEventType.nodeDeleted);
        _syncTimelineCreatedSnapshotsWithNodes();
        _backfillMissingTimelineEvents();
      }
    }

    notifyListeners();
    await _saveToStorage();
  }

  Future<void> clearDataByMode(DeleteDataMode mode) {
    return switch (mode) {
      DeleteDataMode.all => clearDataBySelection(
          deleteNodes: true,
          deleteRevisions: true,
          deleteProgress: true,
        ),
      DeleteDataMode.keepNodes => clearDataBySelection(
          deleteNodes: false,
          deleteRevisions: true,
          deleteProgress: true,
        ),
      DeleteDataMode.keepRevisions => clearDataBySelection(
          deleteNodes: false,
          deleteRevisions: false,
          deleteProgress: true,
        ),
      DeleteDataMode.keepProgress => clearDataBySelection(
          deleteNodes: false,
          deleteRevisions: true,
          deleteProgress: false,
        ),
    };
  }

  /// 清理修订记录后，同步更新初始创建事件中的标题与内容快照
  void _syncTimelineCreatedSnapshotsWithNodes() {
    for (int i = 0; i < _timelineEvents.length; i++) {
      final evt = _timelineEvents[i];
      if (evt.type == TimelineEventType.nodeCreated) {
        final node = _nodes.where((n) => n.id == evt.targetId).firstOrNull;
        if (node != null) {
          _timelineEvents[i] = TimelineEventModel(
            id: evt.id,
            type: evt.type,
            time: evt.time,
            targetId: evt.targetId,
            secondaryId: evt.secondaryId,
            title: node.title,
            content: node.content,
            isPrompt: node.isPrompt,
            isArchived: node.isArchived,
            x: node.x,
            y: node.y,
            nodeIds: evt.nodeIds,
          );
        }
      }
    }
  }

  Future<void> clearAllHistoryData() =>
      clearDataByMode(DeleteDataMode.keepRevisions);

  // ==========================================
  // 归档管理模式与快速归档分类
  // ==========================================

  void startArchiveMode() {
    _isArchiveMode = true;
    _selectedArchivePresetId = null;
    _archiveSelectedIds.clear();
    for (final n in _nodes) {
      if (n.isArchived) {
        _archiveSelectedIds.add(n.id);
      }
    }
    _selectedNodeId = null;
    _selectedConnection = null;
    _multiSelectedNodeIds.clear();
    notifyListeners();
  }

  void toggleArchiveSelection(String id) {
    if (_archiveSelectedIds.contains(id)) {
      _archiveSelectedIds.remove(id);
    } else {
      _archiveSelectedIds.add(id);
    }

    if (_selectedArchivePresetId != null) {
      final presetIdx =
          _archivePresets.indexWhere((p) => p.id == _selectedArchivePresetId);
      if (presetIdx != -1) {
        _archivePresets[presetIdx].archivedNodeIds
          ..clear()
          ..addAll(_archiveSelectedIds);
        notifyListeners();
        _saveToStorage();
        return;
      }
    }

    notifyListeners();
  }

  void addArchivePreset(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;

    final preset = ArchivePresetModel(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: trimmed,
      archivedNodeIds: Set<String>.from(_archiveSelectedIds),
    );
    _archivePresets.add(preset);
    _selectedArchivePresetId = preset.id;
    notifyListeners();
    _saveToStorage();
  }

  void selectArchivePreset(String presetId) {
    if (_selectedArchivePresetId == presetId) {
      _selectedArchivePresetId = null;
      notifyListeners();
      return;
    }

    final idx = _archivePresets.indexWhere((p) => p.id == presetId);
    if (idx == -1) return;

    _selectedArchivePresetId = presetId;
    final validNodeIds =
        _nodes.where((n) => !n.isPrompt).map((n) => n.id).toSet();
    _archiveSelectedIds
      ..clear()
      ..addAll(
        _archivePresets[idx]
            .archivedNodeIds
            .where((id) => validNodeIds.contains(id)),
      );
    notifyListeners();
  }

  void deleteArchivePreset(String presetId) {
    _archivePresets.removeWhere((p) => p.id == presetId);
    if (_selectedArchivePresetId == presetId) {
      _selectedArchivePresetId = null;
    }
    notifyListeners();
    _saveToStorage();
  }

  void saveArchiveSelections() {
    for (final n in _nodes) {
      n.isArchived = _archiveSelectedIds.contains(n.id);
    }
    _isArchiveMode = false;
    _selectedArchivePresetId = null;
    _archiveSelectedIds.clear();
    notifyListeners();
    _saveToStorage();
  }

  void cancelArchiveMode() {
    _isArchiveMode = false;
    _selectedArchivePresetId = null;
    _archiveSelectedIds.clear();
    notifyListeners();
  }

  // ==========================================
  // 日期归属与当日完成状态判定
  // ==========================================

  void setDayStartHourOffset(int hours) {
    _dayStartHourOffset = hours.clamp(0, 12);
    notifyListeners();
    _saveToStorage();
  }

  DateTime getEffectiveDate(DateTime dt) {
    if (dt.hour == 0 && dt.minute == 0 && dt.second == 0 && dt.millisecond == 0) {
      return DateTime(dt.year, dt.month, dt.day);
    }
    final adjusted = dt.subtract(Duration(hours: _dayStartHourOffset));
    return DateTime(adjusted.year, adjusted.month, adjusted.day);
  }

  String formatRecordDate(DateTime dt) {
    final d = getEffectiveDate(dt);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  bool isNodeCompletedToday(FocusNodeModel node) {
    if (node.isPrompt) return false;
    final today = getEffectiveDate(DateTime.now());
    return _history.any((r) =>
        !r.isEdit &&
        r.nodeId == node.id &&
        (r.delta != 0 || r.isSkip) &&
        _isSameDay(getEffectiveDate(r.time), today));
  }

  bool isNodeActiveToday(FocusNodeModel node) {
    if (node.isPrompt) return true;
    return !isNodeCompletedToday(node);
  }

  // ==========================================
  // 标签管理 (增加、减少与跳过隔离)
  // ==========================================

  List<String> getHistoricalTags({required bool isIncrease, bool isSkip = false}) {
    final Set<String> tagSet = {};
    for (final record in _history) {
      if (record.isEdit) continue;
      final bool match;
      if (isSkip) {
        match = record.isSkip;
      } else {
        match = !record.isSkip && (isIncrease ? record.delta > 0 : record.delta < 0);
      }
      if (match && record.tags != null) {
        tagSet.addAll(record.tags!);
      }
    }
    return tagSet.toList();
  }

  // ==========================================
  // 节点拖拽排序 (排除已归档节点)
  // ==========================================

  void reorderNodes(int oldIndex, int newIndex) {
    final visible = _nodes
        .where((n) => !n.isPrompt && !n.isArchived && isNodeActiveToday(n))
        .toList();
    if (oldIndex < 0 || oldIndex >= visible.length) return;

    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final movedItem = visible.removeAt(oldIndex);
    visible.insert(newIndex, movedItem);

    final visibleIds = visible.map((n) => n.id).toSet();
    int vIdx = 0;
    for (int i = 0; i < _nodes.length; i++) {
      if (visibleIds.contains(_nodes[i].id)) {
        _nodes[i] = visible[vIdx++];
      }
    }

    notifyListeners();
    _saveToStorage();
  }

  // ==========================================
  // 大节点管理
  // ==========================================

  void startGroupSelectMode() {
    _isGroupSelectMode = true;
    _groupSelectedNodeIds.clear();
    _multiSelectedNodeIds.clear();
    _selectedNodeId = null;
    _selectedConnection = null;
    notifyListeners();
  }

  void cancelGroupSelectMode() {
    _isGroupSelectMode = false;
    _groupSelectedNodeIds.clear();
    notifyListeners();
  }

  void toggleNodeInGroupSelect(String id) {
    if (_groupSelectedNodeIds.contains(id)) {
      _groupSelectedNodeIds.remove(id);
    } else {
      _groupSelectedNodeIds.add(id);
    }
    notifyListeners();
  }

  void addGroup({required String title, required Set<String> nodeIds}) {
    if (nodeIds.isEmpty) return;
    final now = DateTime.now();
    final group = FocusGroupModel(
      id: now.millisecondsSinceEpoch.toString(),
      title: title,
      nodeIds: nodeIds,
      createdAt: now,
    );
    _groups.add(group);
    _timelineEvents.add(
      TimelineEventModel(
        id: 'evt_${now.microsecondsSinceEpoch}',
        type: TimelineEventType.groupAdded,
        time: now,
        targetId: group.id,
        title: title,
        nodeIds: nodeIds.toList(),
      ),
    );
    notifyListeners();
    _saveToStorage();
  }

  void deleteGroup(String groupId) {
    final targetGroup = _groups.where((g) => g.id == groupId).firstOrNull;
    final now = DateTime.now();

    if (targetGroup != null) {
      _timelineEvents.add(
        TimelineEventModel(
          id: 'evt_${now.microsecondsSinceEpoch}',
          type: TimelineEventType.groupRemoved,
          time: now,
          targetId: groupId,
          title: targetGroup.title,
          nodeIds: targetGroup.nodeIds.toList(),
        ),
      );
    }

    _groups.removeWhere((g) => g.id == groupId);
    _connections.removeWhere((conn) => conn.fromId == groupId || conn.toId == groupId);
    if (_selectedConnection != null &&
        (_selectedConnection!.fromId == groupId || _selectedConnection!.toId == groupId)) {
      _selectedConnection = null;
    }
    notifyListeners();
    _saveToStorage();
  }

  // ==========================================
  // 连线管理
  // ==========================================

  void selectConnection(FocusConnection? conn) {
    _selectedConnection = conn;
    if (conn != null) {
      _selectedNodeId = null;
      _multiSelectedNodeIds.clear();
    }
    notifyListeners();
  }

  bool addConnection(String nodeAId, String nodeBId) {
    if (nodeAId == nodeBId) return false;
    final conn = FocusConnection(fromId: nodeAId, toId: nodeBId);
    final isNew = _connections.add(conn);
    if (isNew) {
      final now = DateTime.now();
      _timelineEvents.add(
        TimelineEventModel(
          id: 'evt_${now.microsecondsSinceEpoch}',
          type: TimelineEventType.connectionAdded,
          time: now,
          targetId: nodeAId,
          secondaryId: nodeBId,
        ),
      );
      notifyListeners();
      _saveToStorage();
    }
    return isNew;
  }

  void deleteConnection(FocusConnection conn) {
    final removed = _connections.remove(conn);
    if (removed) {
      final now = DateTime.now();
      _timelineEvents.add(
        TimelineEventModel(
          id: 'evt_${now.microsecondsSinceEpoch}',
          type: TimelineEventType.connectionRemoved,
          time: now,
          targetId: conn.fromId,
          secondaryId: conn.toId,
        ),
      );
    }
    if (_selectedConnection == conn) {
      _selectedConnection = null;
    }
    notifyListeners();
    _saveToStorage();
  }

  // ==========================================
  // 国策节点增删改查
  // ==========================================

  void selectNode(String? id) {
    if (_selectedNodeId == id) {
      _selectedNodeId = null;
    } else {
      _selectedNodeId = id;
      _selectedConnection = null;
      if (id != null) {
        _multiSelectedNodeIds.clear();
      }
    }
    notifyListeners();
  }

  void updateNodePosition(String id, double x, double y, {bool save = true}) {
    setNodesPositions({id: (x: x, y: y)}, save: save);
  }

  void addNode({
    required String title,
    required String content,
    bool isPrompt = false,
    bool promptNoteOnIncrease = true,
    bool promptNoteOnDecrease = true,
    List<NumericAttribute>? numericAttributes,
    double? x,
    double? y,
  }) {
    double targetX = x ?? 3000.0;
    double targetY = y ?? 3000.0;

    if (x == null && y == null && _nodes.isNotEmpty) {
      double sumX = 0;
      double sumY = 0;
      for (final n in _nodes) {
        sumX += (n.x ?? 3000.0);
        sumY += (n.y ?? 3000.0);
      }
      targetX = sumX / _nodes.length;
      targetY = sumY / _nodes.length;
    }

    final now = DateTime.now();
    final newNode = FocusNodeModel(
      id: now.millisecondsSinceEpoch.toString(),
      title: title,
      content: content,
      isPrompt: isPrompt,
      promptNoteOnIncrease: promptNoteOnIncrease,
      promptNoteOnDecrease: promptNoteOnDecrease,
      numericAttributes: numericAttributes,
      x: targetX,
      y: targetY,
      createdAt: now,
    );
    _nodes.add(newNode);
    _timelineEvents.add(
      TimelineEventModel(
        id: 'evt_${now.microsecondsSinceEpoch}',
        type: TimelineEventType.nodeCreated,
        time: now,
        targetId: newNode.id,
        title: title,
        content: content,
        isPrompt: isPrompt,
        isArchived: false,
        x: targetX,
        y: targetY,
      ),
    );
    notifyListeners();
    _saveToStorage();
  }

  void deleteNode(String id) {
    deleteNodes([id]);
  }

  void updateNode(
    String id,
    String newTitle,
    String newContent, {
    bool? promptNoteOnIncrease,
    bool? promptNoteOnDecrease,
    List<NumericAttribute>? numericAttributes,
    List<AttributeChange>? attributeChanges,
    bool recordToHistory = false,
  }) {
    final target = _nodes.firstWhere((n) => n.id == id);
    final prevTitle = target.title;
    final prevContent = target.content;
    final now = DateTime.now();

    if (promptNoteOnIncrease != null) {
      target.promptNoteOnIncrease = promptNoteOnIncrease;
    }
    if (promptNoteOnDecrease != null) {
      target.promptNoteOnDecrease = promptNoteOnDecrease;
    }

    if (attributeChanges != null) {
      for (final change in attributeChanges) {
        if (change.type == 0 &&
            change.oldName != null &&
            change.newName != null &&
            change.oldName != change.newName) {
          for (final record in _history) {
            if (record.nodeId == id && record.attributeDeltas != null) {
              if (record.attributeDeltas!.containsKey(change.oldName)) {
                final val = record.attributeDeltas!.remove(change.oldName)!;
                record.attributeDeltas![change.newName!] = val;
              }
            }
          }
        } else if (change.type == -1 && change.oldName != null) {
          for (final record in _history) {
            if (record.nodeId == id && record.attributeDeltas != null) {
              record.attributeDeltas!.remove(change.oldName);
            }
          }
        }
      }
    }

    target.title = newTitle;
    target.content = newContent;
    if (numericAttributes != null) {
      target.numericAttributes = List.from(numericAttributes);
    }

    if (prevTitle != newTitle || prevContent != newContent) {
      _timelineEvents.add(
        TimelineEventModel(
          id: 'evt_${now.microsecondsSinceEpoch}',
          type: TimelineEventType.nodeUpdated,
          time: now,
          targetId: id,
          title: newTitle,
          content: newContent,
          isPrompt: target.isPrompt,
        ),
      );
    }

    if (recordToHistory) {
      target.version += 1;
      _history.add(
        ProgressRecord(
          id: now.millisecondsSinceEpoch.toString(),
          nodeId: target.id,
          nodeTitle: target.title,
          delta: 0,
          resultProgress: target.progress,
          revision: target.version,
          isEdit: true,
          oldTitle: prevTitle,
          newTitle: newTitle,
          oldContent: prevContent,
          newContent: newContent,
          attributeChanges: attributeChanges,
          time: now,
        ),
      );
    }

    notifyListeners();
    _saveToStorage();
  }

  // ==========================================
  // 打卡流水（增加、减少、跳过）与编辑重算
  // ==========================================

  void changeProgress(
    String id,
    int delta, {
    String? note,
    List<String>? tags,
    Map<String, double>? attributeDeltas,
    DateTime? recordDate,
  }) {
    final target = _nodes.firstWhere((n) => n.id == id);
    if (target.isPrompt) return;

    target.progress += delta;
    if (delta > 0) {
      target.increaseCount += 1;
    } else if (delta < 0) {
      target.decreaseCount += 1;
    }

    if (note != null && note.trim().isNotEmpty) {
      target.latestNote = note.trim();
    }

    if (attributeDeltas != null && attributeDeltas.isNotEmpty) {
      for (final attr in target.numericAttributes) {
        if (attributeDeltas.containsKey(attr.name)) {
          final addVal = attributeDeltas[attr.name]!;
          attr.totalValue += addVal;
          attr.count += 1;
        }
      }
    }

    _history.add(
      ProgressRecord(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        nodeId: target.id,
        nodeTitle: target.title,
        delta: delta,
        resultProgress: target.progress,
        note: (note != null && note.trim().isNotEmpty) ? note.trim() : null,
        tags: (tags != null && tags.isNotEmpty) ? tags : null,
        attributeDeltas: attributeDeltas,
        time: recordDate ?? DateTime.now(),
      ),
    );
    notifyListeners();
    _saveToStorage();
  }

  void skipNode(
    String id, {
    required String reason,
    List<String>? tags,
    DateTime? recordDate,
  }) {
    final target = _nodes.firstWhere((n) => n.id == id);
    if (target.isPrompt) return;

    final trimmedReason = reason.trim();
    if (trimmedReason.isNotEmpty) {
      target.latestNote = trimmedReason;
    }

    _history.add(
      ProgressRecord(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        nodeId: target.id,
        nodeTitle: target.title,
        delta: 0,
        resultProgress: target.progress,
        isSkip: true,
        note: trimmedReason,
        tags: (tags != null && tags.isNotEmpty) ? tags : null,
        time: recordDate ?? DateTime.now(),
      ),
    );
    notifyListeners();
    _saveToStorage();
  }

  void updateRecord({
    required String recordId,
    required DateTime newDate,
    int? newDelta,
    bool? newIsSkip,
    String? newNote,
    List<String>? newTags,
    Map<String, double>? newAttributeDeltas,
  }) {
    final index = _history.indexWhere((r) => r.id == recordId);
    if (index == -1) return;
    final oldRecord = _history[index];
    if (oldRecord.isEdit) return;

    final finalIsSkip = newIsSkip ?? oldRecord.isSkip;
    final finalDelta = finalIsSkip ? 0 : (newDelta ?? oldRecord.delta);

    final nodeIndex = _nodes.indexWhere((n) => n.id == oldRecord.nodeId);
    if (nodeIndex != -1) {
      final node = _nodes[nodeIndex];
      for (final attr in node.numericAttributes) {
        final oldRaw = oldRecord.isSkip
            ? null
            : oldRecord.attributeDeltas?[attr.name];
        final newRaw =
            finalIsSkip ? null : newAttributeDeltas?[attr.name];

        final hadOld = oldRaw != null && oldRaw != 0;
        final hasNew = newRaw != null && newRaw != 0;

        final oldVal = hadOld ? oldRaw : 0.0;
        final newVal = hasNew ? newRaw : 0.0;

        attr.totalValue += (newVal - oldVal);
        if (!hadOld && hasNew) {
          attr.count += 1;
        } else if (hadOld && !hasNew) {
          attr.count = (attr.count - 1).clamp(0, 999999);
        }
      }

      if (oldRecord.note == node.latestNote && newNote != null) {
        node.latestNote = newNote.trim().isEmpty ? null : newNote.trim();
      }
    }

    final updatedRecord = ProgressRecord(
      id: oldRecord.id,
      nodeId: oldRecord.nodeId,
      nodeTitle: oldRecord.nodeTitle,
      delta: finalDelta,
      resultProgress: oldRecord.resultProgress,
      note: newNote?.trim().isEmpty == true ? null : newNote?.trim(),
      tags: (newTags != null && newTags.isNotEmpty) ? newTags : null,
      attributeDeltas: finalIsSkip ? null : newAttributeDeltas,
      revision: oldRecord.revision,
      isEdit: oldRecord.isEdit,
      isSkip: finalIsSkip,
      oldTitle: oldRecord.oldTitle,
      newTitle: oldRecord.newTitle,
      oldContent: oldRecord.oldContent,
      newContent: oldRecord.newContent,
      attributeChanges: oldRecord.attributeChanges,
      time: newDate,
    );

    _history[index] = updatedRecord;
    _recalculateNodeStats(oldRecord.nodeId);
    notifyListeners();
    _saveToStorage();
  }

  void _recalculateNodeStats(String nodeId) {
    final nodeIndex = _nodes.indexWhere((n) => n.id == nodeId);
    if (nodeIndex == -1) return;
    final node = _nodes[nodeIndex];

    final indexedRecords = <MapEntry<int, ProgressRecord>>[];
    for (int i = 0; i < _history.length; i++) {
      if (_history[i].nodeId == nodeId) {
        indexedRecords.add(MapEntry(i, _history[i]));
      }
    }

    indexedRecords.sort((a, b) {
      final cmp = a.value.time.compareTo(b.value.time);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });

    int runningProgress = 0;
    int incCount = 0;
    int decCount = 0;

    for (final entry in indexedRecords) {
      final idx = entry.key;
      final r = entry.value;
      if (!r.isEdit && !r.isSkip) {
        runningProgress += r.delta;
        if (r.delta > 0) {
          incCount++;
        } else if (r.delta < 0) {
          decCount++;
        }
      }
      _history[idx] = ProgressRecord(
        id: r.id,
        nodeId: r.nodeId,
        nodeTitle: r.nodeTitle,
        delta: r.delta,
        resultProgress: runningProgress,
        note: r.note,
        tags: r.tags,
        attributeDeltas: r.attributeDeltas,
        revision: r.revision,
        isEdit: r.isEdit,
        isSkip: r.isSkip,
        oldTitle: r.oldTitle,
        newTitle: r.newTitle,
        oldContent: r.oldContent,
        newContent: r.newContent,
        attributeChanges: r.attributeChanges,
        time: r.time,
      );
    }

    node.progress = runningProgress;
    node.increaseCount = incCount;
    node.decreaseCount = decCount;
  }

  void deleteRecord(String recordId) {
    final index = _history.indexWhere((r) => r.id == recordId);
    if (index == -1) return;
    final record = _history[index];
    if (record.isEdit) return;

    final nodeIndex = _nodes.indexWhere((n) => n.id == record.nodeId);
    if (nodeIndex != -1) {
      final node = _nodes[nodeIndex];
      if (!record.isSkip && record.attributeDeltas != null) {
        for (final entry in record.attributeDeltas!.entries) {
          final attrIndex =
              node.numericAttributes.indexWhere((a) => a.name == entry.key);
          if (attrIndex != -1) {
            final attr = node.numericAttributes[attrIndex];
            attr.totalValue -= entry.value;
            attr.count = (attr.count - 1).clamp(0, 999999);
          }
        }
      }

      if (node.latestNote == record.note) {
        final remainingNotes = _history
            .where((r) =>
                r.id != recordId &&
                r.nodeId == node.id &&
                r.note != null &&
                r.note!.isNotEmpty)
            .toList();
        node.latestNote =
            remainingNotes.isNotEmpty ? remainingNotes.first.note : null;
      }
    }

    _history.removeAt(index);
    _recalculateNodeStats(record.nodeId);
    notifyListeners();
    _saveToStorage();
  }
}