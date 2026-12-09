import 'package:flutter/material.dart';
import '../../core/app_theme.dart';
import '../../core/progress_color_helper.dart';
import '../../engine/rsip_engine.dart';
import '../../models/focus_node_model.dart';

class StatisticsView extends StatefulWidget {
  final RsipEngine engine;

  const StatisticsView({super.key, required this.engine});

  @override
  State<StatisticsView> createState() => _StatisticsViewState();
}

class _NodeStreakOverview {
  final FocusNodeModel node;
  final int currentConsecutive;
  final int maxConsecutive;
  final int currentDays;
  final int maxDays;
  final int skipCount;

  const _NodeStreakOverview({
    required this.node,
    required this.currentConsecutive,
    required this.maxConsecutive,
    required this.currentDays,
    required this.maxDays,
    required this.skipCount,
  });
}

class _StatisticsViewState extends State<StatisticsView> {
  DateTime? _selectedHeatmapDate;
  int _selectedHeatmapPos = 0;
  int _selectedHeatmapNeg = 0;
  int _selectedHeatmapSkip = 0;

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _formatDate(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.engine,
      builder: (context, _) {
        final normalNodes = widget.engine.nodes
            .where((n) => !n.isPrompt && !n.isArchived)
            .toList();

        final allActionRecords = widget.engine.history
            .where((r) => !r.isEdit && (r.delta != 0 || r.isSkip))
            .toList();

        final today = widget.engine.getEffectiveDate(DateTime.now());

        // 1. 统计正负次数、跳过次数与胜率（胜率排除跳过）
        final totalCount = allActionRecords.length;
        final posCount =
            allActionRecords.where((r) => !r.isSkip && r.delta > 0).length;
        final negCount =
            allActionRecords.where((r) => !r.isSkip && r.delta < 0).length;
        final skipCount = allActionRecords.where((r) => r.isSkip).length;

        final validDecisionCount = posCount + negCount;
        final winRate = validDecisionCount > 0
            ? (posCount / validDecisionCount * 100.0)
            : 0.0;

        // 2. 全局连续天数（跳过日透传冻结，不影响连续性）
        final globalStreakStats = widget.engine.getGlobalStreakStats();

        // 按天汇总用于热力图与活跃天数
        final Set<DateTime> activeDays = {};
        final Map<DateTime, ({int pos, int neg, int skip})> dailyBreakdown = {};
        for (final r in allActionRecords) {
          final d = widget.engine.getEffectiveDate(r.time);
          if (!r.isSkip) {
            activeDays.add(d);
          }
          final prev = dailyBreakdown[d] ?? (pos: 0, neg: 0, skip: 0);
          if (r.isSkip) {
            dailyBreakdown[d] =
                (pos: prev.pos, neg: prev.neg, skip: prev.skip + 1);
          } else if (r.delta > 0) {
            dailyBreakdown[d] =
                (pos: prev.pos + 1, neg: prev.neg, skip: prev.skip);
          } else {
            dailyBreakdown[d] =
                (pos: prev.pos, neg: prev.neg + 1, skip: prev.skip);
          }
        }

        // 3. 全局平均健康得分 & 连续性专项统计
        double avgScore = 0.0;
        final List<MapEntry<FocusNodeModel, NodeScoreResult>> scoredNodes = [];
        final List<_NodeStreakOverview> streakList = [];

        for (final n in normalNodes) {
          final scoreRes = widget.engine.getNodeScore(n.id);
          final curCons = widget.engine.getNodeConsecutiveCount(n.id);
          final maxCons = widget.engine.getNodeMaxConsecutiveCount(n.id);
          final nodeSkips = allActionRecords
              .where((r) => r.nodeId == n.id && r.isSkip)
              .length;

          scoredNodes.add(MapEntry(n, scoreRes));
          streakList.add(
            _NodeStreakOverview(
              node: n,
              currentConsecutive: curCons,
              maxConsecutive: maxCons,
              currentDays: scoreRes.streak,
              maxDays: scoreRes.maxStreak,
              skipCount: nodeSkips,
            ),
          );
        }

        if (scoredNodes.isNotEmpty) {
          final totalScore =
              scoredNodes.fold<double>(0.0, (sum, e) => sum + e.value.score);
          avgScore = totalScore / scoredNodes.length;
        }

        scoredNodes.sort((a, b) => b.value.score.compareTo(a.value.score));

        // 连续性聚合指标
        streakList.sort((a, b) {
          final cmp = b.currentConsecutive.compareTo(a.currentConsecutive);
          if (cmp != 0) return cmp;
          return b.maxConsecutive.compareTo(a.maxConsecutive);
        });

        final activeStreakNodeCount =
            streakList.where((s) => s.currentConsecutive > 0).length;
        final double avgCurrentConsecutive = streakList.isEmpty
            ? 0.0
            : streakList.fold<int>(0, (s, e) => s + e.currentConsecutive) /
                streakList.length;

        _NodeStreakOverview? bestCurrentStreakNode;
        _NodeStreakOverview? bestMaxStreakNode;
        for (final item in streakList) {
          if (bestCurrentStreakNode == null ||
              item.currentConsecutive >
                  bestCurrentStreakNode.currentConsecutive) {
            bestCurrentStreakNode = item;
          }
          if (bestMaxStreakNode == null ||
              item.maxConsecutive > bestMaxStreakNode.maxConsecutive) {
            bestMaxStreakNode = item;
          }
        }

        // 4. 标签归因聚合统计（排除跳过）
        final Map<String, int> posTagCounts = {};
        final Map<String, int> negTagCounts = {};
        for (final r in allActionRecords) {
          if (r.isSkip || r.tags == null || r.tags!.isEmpty) continue;
          for (final tag in r.tags!) {
            if (r.delta > 0) {
              posTagCounts[tag] = (posTagCounts[tag] ?? 0) + 1;
            } else if (r.delta < 0) {
              negTagCounts[tag] = (negTagCounts[tag] ?? 0) + 1;
            }
          }
        }

        final sortedPosTags = posTagCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final sortedNegTags = negTagCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        return ListView(
          padding: const EdgeInsets.only(top: 0, bottom: 32),
          children: [
            // 模块一：宏观核心大盘看板
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(bottom: BorderSide(color: AppTheme.borderLight)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '自律效能大盘',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.deepNavy,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _buildMetricTile(
                        label: '习惯健康均分',
                        value: '${avgScore.toStringAsFixed(1)} 分',
                        valColor: ProgressColorHelper.getScoreColor(avgScore),
                        subLabel: '共 ${normalNodes.length} 项活跃国策',
                      ),
                      const SizedBox(width: 8),
                      _buildMetricTile(
                        label: '打卡胜率',
                        value: '${winRate.toStringAsFixed(0)}%',
                        valColor: winRate >= 70
                            ? Colors.green.shade700
                            : (winRate >= 50
                                ? AppTheme.primaryBlue
                                : Colors.orange.shade800),
                        subLabel: '+$posCount / -$negCount · 跳过 $skipCount',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildMetricTile(
                        label: '当前全局连续',
                        value: '${globalStreakStats.currentStreak} 天',
                        valColor: AppTheme.primaryBlue,
                        subLabel: '历史最长 ${globalStreakStats.maxStreak} 天（跳过不断）',
                      ),
                      const SizedBox(width: 8),
                      _buildMetricTile(
                        label: '累计执行天数',
                        value: '${activeDays.length} 天',
                        valColor: AppTheme.deepNavy,
                        subLabel: '共产生 $totalCount 次记录',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // 模块二：连续性统计专项模块
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(
                  top: BorderSide(color: AppTheme.borderLight, width: 0.8),
                  bottom: BorderSide(color: AppTheme.borderLight, width: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '连续性统计',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.deepNavy,
                        ),
                      ),
                      Text(
                        '跳过日自动冻结连续状态',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.blueGrey.shade500,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _buildMetricTile(
                        label: '历史最长全局连续',
                        value: '${globalStreakStats.maxStreak} 天',
                        valColor: AppTheme.primaryBlue,
                        subLabel: '当前 ${globalStreakStats.currentStreak} 天',
                      ),
                      const SizedBox(width: 8),
                      _buildMetricTile(
                        label: '连续中占比',
                        value: '$activeStreakNodeCount / ${normalNodes.length}',
                        valColor: activeStreakNodeCount > 0
                            ? Colors.green.shade700
                            : Colors.black54,
                        subLabel:
                            '均连 ${avgCurrentConsecutive.toStringAsFixed(1)} 次',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildMetricTile(
                        label: '单项当前最高连击',
                        value:
                            '${bestCurrentStreakNode?.currentConsecutive ?? 0} 次',
                        valColor: ProgressColorHelper.getIncreaseColor(
                          bestCurrentStreakNode?.currentConsecutive ?? 0,
                        ),
                        subLabel: (bestCurrentStreakNode != null &&
                                bestCurrentStreakNode.currentConsecutive > 0)
                            ? bestCurrentStreakNode.node.title
                            : '暂无进行中的连击',
                      ),
                      const SizedBox(width: 8),
                      _buildMetricTile(
                        label: '单项历史最高纪录',
                        value:
                            '${bestMaxStreakNode?.maxConsecutive ?? 0} 次',
                        valColor: AppTheme.deepNavy,
                        subLabel: (bestMaxStreakNode != null &&
                                bestMaxStreakNode.maxConsecutive > 0)
                            ? bestMaxStreakNode.node.title
                            : '暂无历史连击纪录',
                      ),
                    ],
                  ),

                  // 国策连续进度明细（对比当前连击与个人最高纪录）
                  if (streakList.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      '各国策连续纪录',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.deepNavy,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...streakList.map((item) => _buildStreakProgressRow(item)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // 模块三：16周打卡贡献热力图
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(
                  top: BorderSide(color: AppTheme.borderLight, width: 0.8),
                  bottom: BorderSide(color: AppTheme.borderLight, width: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '打卡节奏热力图',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.deepNavy,
                          ),
                        ),
                        _buildHeatmapLegend(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildHeatmapGrid(today, dailyBreakdown),
                  if (_selectedHeatmapDate != null) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.bgCanvas,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.borderLight),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline_rounded,
                                size: 14, color: AppTheme.primaryBlue),
                            const SizedBox(width: 6),
                            Text(
                              '${_formatDate(_selectedHeatmapDate!)}：+$_selectedHeatmapPos / -$_selectedHeatmapNeg · 跳过 $_selectedHeatmapSkip',
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.deepNavy),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // 模块四：标签归因与诱因透视
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(
                  top: BorderSide(color: AppTheme.borderLight, width: 0.8),
                  bottom: BorderSide(color: AppTheme.borderLight, width: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '归因分析（标签排行）',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.deepNavy,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _buildTagList(
                          title: '正向动力 Top',
                          tags: sortedPosTags.take(5).toList(),
                          isPositive: true,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _buildTagList(
                          title: '挫折诱因 Top',
                          tags: sortedNegTags.take(5).toList(),
                          isPositive: false,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // 模块五：国策效能榜单
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(
                  top: BorderSide(color: AppTheme.borderLight, width: 0.8),
                  bottom: BorderSide(color: AppTheme.borderLight, width: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '国策效能排行',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.deepNavy,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (scoredNodes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text('暂无国策健康度数据',
                            style:
                                TextStyle(fontSize: 12, color: Colors.black38)),
                      ),
                    )
                  else
                    ...List.generate(scoredNodes.length, (idx) {
                      final item = scoredNodes[idx];
                      final node = item.key;
                      final scoreRes = item.value;
                      final scoreColor =
                          ProgressColorHelper.getScoreColor(scoreRes.score);
                      final scoreBg =
                          ProgressColorHelper.getScoreBgColor(scoreRes.score);

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.bgCanvas,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.borderLight),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: idx < 3
                                    ? AppTheme.primaryBlue
                                        .withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.05),
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '${idx + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: idx < 3
                                      ? AppTheme.primaryBlue
                                      : Colors.black45,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    node.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.deepNavy,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '连续 ${scoreRes.streak} 天（最高 ${scoreRes.maxStreak} 天）· 势能 E=${scoreRes.energy.toStringAsFixed(1)}',
                                    style: const TextStyle(
                                        fontSize: 10, color: Colors.black45),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: scoreBg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: scoreColor.withValues(alpha: 0.35),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                '${scoreRes.score.toStringAsFixed(1)}分',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: scoreColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStreakProgressRow(_NodeStreakOverview item) {
    final double ratio = item.maxConsecutive > 0
        ? (item.currentConsecutive / item.maxConsecutive).clamp(0.0, 1.0)
        : 0.0;
    final bool isAtRecord = item.currentConsecutive > 0 &&
        item.currentConsecutive >= item.maxConsecutive;
    final Color barColor = isAtRecord
        ? AppTheme.primaryBlue
        : (item.currentConsecutive > 0
            ? Colors.green.shade600
            : Colors.black26);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppTheme.bgCanvas,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.node.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.deepNavy,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (isAtRecord)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    '最高纪录',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                ),
              Text(
                '当前 ${item.currentConsecutive} 次 / 最高 ${item.maxConsecutive} 次',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: item.currentConsecutive > 0
                      ? AppTheme.deepNavy
                      : Colors.black45,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          if (item.skipCount > 0) ...[
            const SizedBox(height: 4),
            Text(
              '累计跳过 ${item.skipCount} 次（未中断连续）',
              style: const TextStyle(fontSize: 10, color: Colors.black38),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required String label,
    required String value,
    required Color valColor,
    required String subLabel,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: AppTheme.bgCanvas,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: valColor,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Colors.black38),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeatmapLegend() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildLegendBox(const Color(0xFFCBD5E1)),
        const Text(' 跳过  ', style: TextStyle(fontSize: 10, color: Colors.black38)),
        const Text('少 ', style: TextStyle(fontSize: 10, color: Colors.black38)),
        _buildLegendBox(const Color(0xFFF1F5F9)),
        const SizedBox(width: 3),
        _buildLegendBox(const Color(0xFFBBF7D0)),
        const SizedBox(width: 3),
        _buildLegendBox(const Color(0xFF4ADE80)),
        const SizedBox(width: 3),
        _buildLegendBox(const Color(0xFF16A34A)),
        const SizedBox(width: 3),
        _buildLegendBox(const Color(0xFF064E3B)),
        const Text(' 多', style: TextStyle(fontSize: 10, color: Colors.black38)),
      ],
    );
  }

  Widget _buildLegendBox(Color c) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  Widget _buildHeatmapGrid(
    DateTime today,
    Map<DateTime, ({int pos, int neg, int skip})> dailyBreakdown,
  ) {
    const int numWeeks = 16;
    final int todayWeekday = today.weekday;
    final startMonday = today
        .subtract(Duration(days: (numWeeks - 1) * 7 + (todayWeekday - 1)));

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(numWeeks, (weekIndex) {
          final weekStart = startMonday.add(Duration(days: weekIndex * 7));
          return Column(
            children: List.generate(7, (dayIndex) {
              final cellDate = weekStart.add(Duration(days: dayIndex));
              final isFuture = cellDate.isAfter(today);

              int pos = 0;
              int neg = 0;
              int skip = 0;
              for (final e in dailyBreakdown.entries) {
                if (_isSameDay(e.key, cellDate)) {
                  pos += e.value.pos;
                  neg += e.value.neg;
                  skip += e.value.skip;
                }
              }

              final activeCount = pos + neg;
              Color cellColor = const Color(0xFFF1F5F9);
              if (!isFuture) {
                if (activeCount == 0 && skip > 0) {
                  cellColor = const Color(0xFFCBD5E1);
                } else if (activeCount == 0) {
                  cellColor = const Color(0xFFF1F5F9);
                } else if (activeCount == 1) {
                  cellColor = const Color(0xFFBBF7D0);
                } else if (activeCount == 2) {
                  cellColor = const Color(0xFF4ADE80);
                } else if (activeCount <= 4) {
                  cellColor = const Color(0xFF16A34A);
                } else {
                  cellColor = const Color(0xFF064E3B);
                }
              }

              final isSelected = _selectedHeatmapDate != null &&
                  _isSameDay(_selectedHeatmapDate!, cellDate);

              return GestureDetector(
                onTap: isFuture
                    ? null
                    : () {
                        setState(() {
                          _selectedHeatmapDate = cellDate;
                          _selectedHeatmapPos = pos;
                          _selectedHeatmapNeg = neg;
                          _selectedHeatmapSkip = skip;
                        });
                      },
                child: Container(
                  width: 13,
                  height: 13,
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: isFuture ? Colors.transparent : cellColor,
                    borderRadius: BorderRadius.circular(3),
                    border: isSelected
                        ? Border.all(color: AppTheme.primaryBlue, width: 1.5)
                        : null,
                  ),
                ),
              );
            }),
          );
        }),
      ),
    );
  }

  Widget _buildTagList({
    required String title,
    required List<MapEntry<String, int>> tags,
    required bool isPositive,
  }) {
    final themeColor = isPositive ? Colors.green.shade700 : Colors.red.shade700;
    final bgLight =
        isPositive ? const Color(0xFFF0FDF4) : const Color(0xFFFEF2F2);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bgLight,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: themeColor,
            ),
          ),
          const SizedBox(height: 8),
          if (tags.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '暂无标签沉淀',
                style: TextStyle(fontSize: 11, color: Colors.black38),
              ),
            )
          else
            ...tags.map((e) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '#${e.key}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.deepNavy,
                        ),
                      ),
                    ),
                    Text(
                      '${e.value}次',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: themeColor,
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}