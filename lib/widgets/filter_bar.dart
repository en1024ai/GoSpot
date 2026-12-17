import 'package:flutter/material.dart';

import '../models/place.dart';

/// 篩選狀態（清單與雷達共用）
class PlaceFilter {
  String category = '全部';
  String region = '全部地區';
  String keyword = '';

  /// 全部來源 / 網路收集 / 未註明 / type:<類型> / name:<名稱>
  String source = '全部來源';

  /// 到訪篩選：全部／已到訪／未到訪
  VisitFilter visit = VisitFilter.all;

  bool get hasActiveFilters =>
      category != '全部' ||
      visit != VisitFilter.all ||
      region != '全部地區' ||
      source != '全部來源' ||
      keyword.trim().isNotEmpty;

  void reset() {
    category = '全部';
    region = '全部地區';
    keyword = '';
    source = '全部來源';
    visit = VisitFilter.all;
  }

  /// 精簡條件摘要（收合列顯示用）
  String get summary {
    final parts = <String>[];
    if (category != '全部') parts.add(category);
    if (visit != VisitFilter.all) parts.add(visit.label);
    if (region != '全部地區') parts.add(region);
    if (source != '全部來源') {
      if (source.startsWith('type:')) {
        parts.add(source.substring(5));
      } else if (source.startsWith('name:')) {
        parts.add(source.substring(5));
      } else {
        parts.add(source);
      }
    }
    if (keyword.trim().isNotEmpty) parts.add('「${keyword.trim()}」');
    return parts.isEmpty ? '全部收藏' : parts.join('・');
  }

  List<Place> apply(List<Place> places) {
    final kw = keyword.trim().toLowerCase();
    return places.where((p) {
      if (category != '全部' && p.category != category) return false;
      if (!visit.matches(p)) return false;
      if (region != '全部地區' && p.region != region) return false;
      if (source == '網路收集' && !p.isWebCollected) return false;
      if (source == '未註明' && p.sourceLabel.isNotEmpty) return false;
      if (source.startsWith('type:') && p.sourceType != source.substring(5)) {
        return false;
      }
      if (source.startsWith('name:') && p.sourceName != source.substring(5)) {
        return false;
      }
      if (kw.isNotEmpty) {
        final haystack =
            '${p.name} ${p.address} ${p.notes} ${p.sourceName} ${p.sourceType} ${p.region}'
                .toLowerCase();
        if (!haystack.contains(kw)) return false;
      }
      return true;
    }).toList();
  }
}

/// 可收合篩選列：預設只佔上方精簡一行，點「篩選」才展開；
/// 選好按「套用並收合」或開始滑動清單時自動收起，把畫面還給清單。
class FilterBar extends StatefulWidget {
  const FilterBar({
    super.key,
    required this.filter,
    required this.allPlaces,
    required this.onChanged,
    this.filteredCount,
    this.expanded,
    this.onExpandedChanged,
  });

  final PlaceFilter filter;
  final List<Place> allPlaces;
  final VoidCallback onChanged;

  /// 目前符合條件的筆數（選填，用於精簡列顯示「顯示 X / 共 Y 間」）
  final int? filteredCount;

  /// 外部控制展開狀態（若為 null 則由元件自行管理，預設收合）
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends State<FilterBar> {
  bool _internalExpanded = false;
  late final TextEditingController _keywordController;

  bool get _isExpanded => widget.expanded ?? _internalExpanded;

  void _setExpanded(bool value) {
    if (widget.onExpandedChanged != null) {
      widget.onExpandedChanged!(value);
    } else {
      setState(() => _internalExpanded = value);
    }
  }

  @override
  void initState() {
    super.initState();
    _keywordController = TextEditingController(text: widget.filter.keyword);
  }

  @override
  void didUpdateWidget(FilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_keywordController.text != widget.filter.keyword) {
      _keywordController.text = widget.filter.keyword;
    }
  }

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  void _resetFilters() {
    widget.filter.reset();
    _keywordController.clear();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final theme = Theme.of(context);
    final total = widget.allPlaces.length;
    final shown = widget.filteredCount ?? filter.apply(widget.allPlaces).length;

    if (!_isExpanded) {
      return Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _setExpanded(true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.tune,
                  size: 18,
                  color: filter.hasActiveFilters
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    filter.hasActiveFilters
                        ? '${filter.summary}（$shown/$total 間）'
                        : '篩選條件：全部（共 $total 間）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight:
                          filter.hasActiveFilters ? FontWeight.w600 : null,
                      color: filter.hasActiveFilters
                          ? theme.colorScheme.primary
                          : null,
                    ),
                  ),
                ),
                if (filter.hasActiveFilters)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _resetFilters,
                    child: const Text('清除'),
                  ),
                const SizedBox(width: 4),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () => _setExpanded(true),
                  icon: const Icon(Icons.expand_more, size: 18),
                  label: const Text('篩選'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final regions = <String>{
      for (final p in widget.allPlaces)
        if (p.region.trim().isNotEmpty) p.region.trim(),
    }.toList()
      ..sort();
    final sourceTypes = <String>{
      for (final p in widget.allPlaces)
        if (p.sourceType.trim().isNotEmpty) p.sourceType.trim(),
    }.toList()
      ..sort();
    final sourceNames = <String>{
      for (final p in widget.allPlaces)
        if (p.sourceName.trim().isNotEmpty) p.sourceName.trim(),
    }.toList()
      ..sort();

    final maxPanelHeight = MediaQuery.sizeOf(context).height * 0.48;

    return Card(
      margin: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxPanelHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    '篩選條件（符合 $shown / $total 間）',
                    style: theme.textTheme.titleSmall,
                  ),
                  const Spacer(),
                  if (filter.hasActiveFilters)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _resetFilters,
                      child: const Text('重設'),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.expand_less),
                    tooltip: '收合篩選',
                    onPressed: () => _setExpanded(false),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in ['全部', ...kCategories])
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(c),
                      selected: filter.category == c,
                      onSelected: (_) {
                        filter.category = c;
                        widget.onChanged();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('到訪：'),
                  for (final v in VisitFilter.values)
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(v.label),
                      selected: filter.visit == v,
                      onSelected: (_) {
                        filter.visit = v;
                        widget.onChanged();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: regions.contains(filter.region) ||
                              filter.region == '全部地區'
                          ? filter.region
                          : '全部地區',
                      decoration: const InputDecoration(
                        labelText: '地區',
                        isDense: true,
                      ),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem(
                          value: '全部地區',
                          child: Text('全部地區'),
                        ),
                        for (final r in regions)
                          DropdownMenuItem(value: r, child: Text(r)),
                      ],
                      onChanged: (value) {
                        filter.region = value ?? '全部地區';
                        widget.onChanged();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _validSourceValue(sourceTypes, sourceNames),
                      decoration: const InputDecoration(
                        labelText: '收集來源',
                        isDense: true,
                      ),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem(
                          value: '全部來源',
                          child: Text('全部來源'),
                        ),
                        const DropdownMenuItem(
                          value: '網路收集',
                          child: Text('網路收集'),
                        ),
                        const DropdownMenuItem(
                          value: '未註明',
                          child: Text('未註明'),
                        ),
                        for (final t in sourceTypes)
                          DropdownMenuItem(
                            value: 'type:$t',
                            child: Text('類型：$t'),
                          ),
                        for (final n in sourceNames)
                          DropdownMenuItem(
                            value: 'name:$n',
                            child: Text('名稱：$n'),
                          ),
                      ],
                      onChanged: (value) {
                        filter.source = value ?? '全部來源';
                        widget.onChanged();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _keywordController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: '關鍵字',
                  hintText: '搜尋店名、地址、備註或來源…',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  suffixIcon: _keywordController.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _keywordController.clear();
                            filter.keyword = '';
                            widget.onChanged();
                          },
                        ),
                ),
                onChanged: (value) {
                  filter.keyword = value;
                  widget.onChanged();
                },
                onSubmitted: (_) {
                  FocusScope.of(context).unfocus();
                  _setExpanded(false);
                },
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    _setExpanded(false);
                  },
                  icon: const Icon(Icons.check, size: 18),
                  label: Text('套用並收合（看 $shown 間收藏）'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _validSourceValue(List<String> types, List<String> names) {
    final value = widget.filter.source;
    if (['全部來源', '網路收集', '未註明'].contains(value)) return value;
    if (value.startsWith('type:') && types.contains(value.substring(5))) {
      return value;
    }
    if (value.startsWith('name:') && names.contains(value.substring(5))) {
      return value;
    }
    return '全部來源';
  }
}
