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

  List<Place> apply(List<Place> places) {
    final kw = keyword.trim().toLowerCase();
    return places.where((p) {
      if (category != '全部' && p.category != category) return false;
      if (!visit.matches(p)) return false;
      if (region != '全部地區' && p.region != region) return false;
      if (source == '網路收集' && !p.isWebCollected) return false;
      if (source == '未註明' && p.sourceLabel.isNotEmpty) return false;
      if (source.startsWith('type:') &&
          p.sourceType != source.substring(5)) {
        return false;
      }
      if (source.startsWith('name:') &&
          p.sourceName != source.substring(5)) {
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

class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.filter,
    required this.allPlaces,
    required this.onChanged,
  });

  final PlaceFilter filter;
  final List<Place> allPlaces;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final regions = <String>{
      for (final p in allPlaces)
        if (p.region.trim().isNotEmpty) p.region.trim(),
    }.toList()
      ..sort();
    final sourceTypes = <String>{
      for (final p in allPlaces)
        if (p.sourceType.trim().isNotEmpty) p.sourceType.trim(),
    }.toList()
      ..sort();
    final sourceNames = <String>{
      for (final p in allPlaces)
        if (p.sourceName.trim().isNotEmpty) p.sourceName.trim(),
    }.toList()
      ..sort();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in ['全部', ...kCategories])
                  ChoiceChip(
                    label: Text(c),
                    selected: filter.category == c,
                    onSelected: (_) {
                      filter.category = c;
                      onChanged();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('到訪：'),
                for (final v in VisitFilter.values)
                  ChoiceChip(
                    label: Text(v.label),
                    selected: filter.visit == v,
                    onSelected: (_) {
                      filter.visit = v;
                      onChanged();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: regions.contains(filter.region) ||
                            filter.region == '全部地區'
                        ? filter.region
                        : '全部地區',
                    decoration: const InputDecoration(labelText: '地區'),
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
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _validSourceValue(sourceTypes, sourceNames),
                    decoration: const InputDecoration(labelText: '收集來源'),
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
                          child: Text('依類型：$t'),
                        ),
                      for (final n in sourceNames)
                        DropdownMenuItem(
                          value: 'name:$n',
                          child: Text('依名稱：$n'),
                        ),
                    ],
                    onChanged: (value) {
                      filter.source = value ?? '全部來源';
                      onChanged();
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: const InputDecoration(
                labelText: '關鍵字',
                hintText: '搜尋店名、地址、備註或來源…',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) {
                filter.keyword = value;
                onChanged();
              },
            ),
          ],
        ),
      ),
    );
  }

  String _validSourceValue(List<String> types, List<String> names) {
    final value = filter.source;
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
