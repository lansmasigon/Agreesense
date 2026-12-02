import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../providers/auth_provider.dart';
import '../../core/theme/app_colors.dart';

class CooperativeSupplyData {
  final double projectedSupplyTons;
  final double projectedDemandTons;
  final double projectedSurplusTons;
  final int participatingFarmers;
  final List<String> highRiskCrops;
  final List<String> congestedWindows;
  final List<Map<String, dynamic>> cropSummaries;
  final Map<String, List<Map<String, dynamic>>> weeklyForecastByCrop;
  final List<Map<String, dynamic>> surplusRouting;
  final List<String> barangays;
  final List<String> cropIds;
  final Map<String, Map<String, double>> barangayCropGrid;

  CooperativeSupplyData({
    required this.projectedSupplyTons,
    required this.projectedDemandTons,
    required this.projectedSurplusTons,
    required this.participatingFarmers,
    required this.highRiskCrops,
    required this.congestedWindows,
    required this.cropSummaries,
    required this.weeklyForecastByCrop,
    required this.surplusRouting,
    required this.barangays,
    required this.cropIds,
    required this.barangayCropGrid,
  });
}

String _saturationBand(double index) {
  if (index >= 1.25) return 'Congested';
  if (index >= 1.0) return 'Elevated';
  if (index >= 0.75) return 'Balanced';
  return 'Low';
}

final cooperativeSupplyProvider =
    FutureProvider.autoDispose<CooperativeSupplyData>((ref) async {
  final supabase = ref.watch(supabaseClientProvider);
  final now = DateTime.now();
  final horizonEnd = now.add(const Duration(days: 84)); // 12 weeks

  final cropsRes = await supabase.from('crops').select();
  final demandRes = await supabase.from('demand_baselines').select();
  final declarationsRes = await supabase
      .from('crop_declarations')
      .select(
          'id, farmer_id, crop_id, barangay, area_ha, expected_harvest_date, expected_yield_kg, status')
      .eq('status', 'active');
  final channelsRes = await supabase.from('market_channels').select();

  final Map<String, Map<String, dynamic>> cropMeta = {
    for (final c in (cropsRes as List)) c['id'].toString(): Map<String, dynamic>.from(c),
  };

  final Map<String, double> annualDemandByCrop = {
    for (final d in (demandRes as List))
      d['crop_id'].toString(): (d['annual_demand_tons'] as num?)?.toDouble() ?? 0.0,
  };

  // 90-day / 12-week demand per crop (approx 12/52 of annual demand, fallback to projected_demand_tons)
  double demand12Weeks(String cropId) {
    final annual = annualDemandByCrop[cropId] ?? 0.0;
    if (annual > 0) return annual * (12.0 / 52.0);
    return (cropMeta[cropId]?['projected_demand_tons'] as num?)?.toDouble() ?? 10.0;
  }

  final Set<String> farmerIds = {};
  final Map<String, double> supplyByCrop = {};
  final Map<String, Map<int, double>> weeklySupplyByCrop = {};
  final Map<String, DateTime> peakDateByCrop = {};
  final Map<String, double> peakWeekTonsByCrop = {};
  final Map<String, Map<String, double>> barangayCropGrid = {};
  final Set<String> barangaySet = {};

  for (final row in (declarationsRes as List)) {
    final farmerId = row['farmer_id']?.toString();
    if (farmerId != null) farmerIds.add(farmerId);

    final cropId = row['crop_id']?.toString() ?? 'unknown';
    final brgy = (row['barangay'] as String?)?.trim();
    final barangay = (brgy == null || brgy.isEmpty) ? 'Unknown' : brgy;
    final tons = ((row['expected_yield_kg'] as num?) ?? 0) / 1000.0;

    supplyByCrop[cropId] = (supplyByCrop[cropId] ?? 0.0) + tons;
    barangaySet.add(barangay);
    barangayCropGrid.putIfAbsent(barangay, () => {});
    barangayCropGrid[barangay]![cropId] =
        (barangayCropGrid[barangay]![cropId] ?? 0.0) + tons;

    final harvestStr = row['expected_harvest_date']?.toString();
    final harvestDate = harvestStr != null ? DateTime.tryParse(harvestStr) : null;
    if (harvestDate != null &&
        !harvestDate.isBefore(now.subtract(const Duration(days: 7))) &&
        !harvestDate.isAfter(horizonEnd)) {
      final weekIdx = (harvestDate.difference(now).inDays / 7).floor().clamp(0, 11);
      weeklySupplyByCrop.putIfAbsent(cropId, () => {});
      final updated = (weeklySupplyByCrop[cropId]![weekIdx] ?? 0.0) + tons;
      weeklySupplyByCrop[cropId]![weekIdx] = updated;

      if (updated > (peakWeekTonsByCrop[cropId] ?? 0.0)) {
        peakWeekTonsByCrop[cropId] = updated;
        peakDateByCrop[cropId] = harvestDate;
      }
    }
  }

  final allCropIds = <String>{...cropMeta.keys, ...supplyByCrop.keys}.toList()..sort();
  double totalSupply = 0;
  double totalDemand = 0;
  double totalSurplus = 0;
  final List<String> highRiskCrops = [];
  final Set<String> congestedWindows = {};
  final List<Map<String, dynamic>> cropSummaries = [];
  final Map<String, List<Map<String, dynamic>>> weeklyForecastByCrop = {};

  for (final cropId in allCropIds) {
    final supply = supplyByCrop[cropId] ?? 0.0;
    final demand = demand12Weeks(cropId);
    final surplus = (supply - demand) > 0 ? (supply - demand) : 0.0;
    final satIndex = demand > 0 ? supply / demand : 0.0;
    final band = _saturationBand(satIndex);

    totalSupply += supply;
    totalDemand += demand;
    totalSurplus += surplus;

    if (band == 'Congested' || band == 'Elevated') {
      highRiskCrops.add(cropMeta[cropId]?['name']?.toString() ?? cropId);
    }

    final weeklyDemand = demand / 12.0;
    final List<Map<String, dynamic>> weeks = [];
    for (int w = 0; w < 12; w++) {
      final wSupply = weeklySupplyByCrop[cropId]?[w] ?? 0.0;
      final isCongested = weeklyDemand > 0 && wSupply > weeklyDemand * 1.25;
      if (isCongested) {
        final weekStart = now.add(Duration(days: w * 7));
        congestedWindows.add('W${w + 1} (${weekStart.month}/${weekStart.day})');
      }
      weeks.add({
        'week': w + 1,
        'supply': wSupply,
        'demand': weeklyDemand,
        'congested': isCongested,
      });
    }
    weeklyForecastByCrop[cropId] = weeks;

    final peakDate = peakDateByCrop[cropId];
    String recommendation = 'Supply is within normal capacity.';
    if (band == 'Congested') {
      recommendation =
          'Stagger planting by 2–3 weeks, route surplus to cooperative buy-back, or intercrop with lower-saturation crops.';
    } else if (band == 'Elevated') {
      recommendation =
          'Coordinate harvest dates across barangays and pre-book market channel capacity.';
    } else if (band == 'Low' && supply > 0) {
      recommendation =
          'Room to expand planting or shift acreage from congested crops.';
    }

    cropSummaries.add({
      'crop_id': cropId,
      'name': cropMeta[cropId]?['name']?.toString() ?? cropId,
      'supply': supply,
      'demand': demand,
      'surplus': surplus,
      'saturation_index': satIndex,
      'band': band,
      'peak_date': peakDate != null
          ? '${peakDate.year}-${peakDate.month.toString().padLeft(2, '0')}-${peakDate.day.toString().padLeft(2, '0')}'
          : 'No peak in 12w',
      'recommendation': recommendation,
    });
  }

  cropSummaries.sort((a, b) =>
      (b['saturation_index'] as double).compareTo(a['saturation_index'] as double));

  // Surplus routing against market_channels
  final List<Map<String, dynamic>> surplusRouting = [];
  for (final mc in (channelsRes as List)) {
    final capacity = (mc['capacity_tons'] as num?)?.toDouble() ?? 0.0;
    final eligible = (mc['eligible_crops'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final matchingSurplus = cropSummaries
        .where((c) => eligible.isEmpty || eligible.contains(c['crop_id']))
        .fold<double>(0.0, (sum, c) => sum + (c['surplus'] as double));
    final absorbable = capacity > 0 ? matchingSurplus.clamp(0.0, capacity) : matchingSurplus;

    surplusRouting.add({
      'name': mc['name']?.toString() ?? 'Unknown Channel',
      'type': mc['type']?.toString() ?? 'N/A',
      'eligible_crops': eligible.isEmpty ? 'All crops' : eligible.join(', '),
      'capacity_tons': capacity,
      'price_per_kg': (mc['price_per_kg'] as num?)?.toDouble(),
      'absorbable_tons': absorbable,
    });
  }

  final barangays = barangaySet.toList()..sort();

  return CooperativeSupplyData(
    projectedSupplyTons: totalSupply,
    projectedDemandTons: totalDemand,
    projectedSurplusTons: totalSurplus,
    participatingFarmers: farmerIds.length,
    highRiskCrops: highRiskCrops,
    congestedWindows: congestedWindows.toList()..sort(),
    cropSummaries: cropSummaries,
    weeklyForecastByCrop: weeklyForecastByCrop,
    surplusRouting: surplusRouting,
    barangays: barangays,
    cropIds: allCropIds,
    barangayCropGrid: barangayCropGrid,
  );
});

class CooperativeSupplyScreen extends ConsumerStatefulWidget {
  const CooperativeSupplyScreen({super.key});

  @override
  ConsumerState<CooperativeSupplyScreen> createState() =>
      _CooperativeSupplyScreenState();
}

class _CooperativeSupplyScreenState extends ConsumerState<CooperativeSupplyScreen> {
  String? _selectedCropId;

  Color _bandColor(String band) {
    switch (band) {
      case 'Congested':
        return AppColors.danger;
      case 'Elevated':
        return AppColors.warning;
      case 'Balanced':
        return AppColors.primary;
      default:
        return AppColors.information;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dataAsync = ref.watch(cooperativeSupplyProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: dataAsync.when(
        loading: () =>
            const Center(child: CircularProgressIndicator(color: AppColors.primary)),
        error: (err, _) => Center(child: Text('Error loading forecast: $err')),
        data: (data) {
          final selectedCrop = _selectedCropId ??
              (data.cropSummaries.isNotEmpty
                  ? data.cropSummaries.first['crop_id'] as String
                  : null);
          final weeks = selectedCrop != null
              ? (data.weeklyForecastByCrop[selectedCrop] ?? [])
              : <Map<String, dynamic>>[];

          return SingleChildScrollView(
            padding: const EdgeInsets.all(40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cooperative Supply Coordination',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.5,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Plan upcoming 12-week supply, spot congested harvest windows, and route surplus to market channels.',
                  style: TextStyle(color: AppColors.secondaryText, fontSize: 14),
                ),
                const SizedBox(height: 28),

                // 1. Supply Overview
                Row(
                  children: [
                    _kpiCard('Projected Supply',
                        '${data.projectedSupplyTons.toStringAsFixed(1)} t', AppColors.primary),
                    const SizedBox(width: 16),
                    _kpiCard('12-Week Demand',
                        '${data.projectedDemandTons.toStringAsFixed(1)} t', AppColors.information),
                    const SizedBox(width: 16),
                    _kpiCard('Projected Surplus',
                        '${data.projectedSurplusTons.toStringAsFixed(1)} t', AppColors.warning),
                    const SizedBox(width: 16),
                    _kpiCard('Participating Farmers',
                        '${data.participatingFarmers}', AppColors.accent),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    _alertChip(
                      'High-Risk Crops',
                      data.highRiskCrops.isEmpty
                          ? 'None'
                          : data.highRiskCrops.join(', '),
                      AppColors.danger,
                    ),
                    _alertChip(
                      'Congested Windows',
                      data.congestedWindows.isEmpty
                          ? 'None'
                          : data.congestedWindows.take(5).join(', '),
                      AppColors.warning,
                    ),
                  ],
                ),

                const SizedBox(height: 40),

                // 2. Crop-by-Crop 12-Week Forecast
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '12-Week Crop Supply Forecast',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    if (selectedCrop != null)
                      DropdownButton<String>(
                        value: selectedCrop,
                        items: data.cropSummaries
                            .map((c) => DropdownMenuItem<String>(
                                  value: c['crop_id'] as String,
                                  child: Text(c['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (val) => setState(() => _selectedCropId = val),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  height: 280,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: weeks.isEmpty
                      ? const Center(child: Text('No weekly forecast data'))
                      : BarChart(
                          BarChartData(
                            alignment: BarChartAlignment.spaceAround,
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) => Text(
                                    'W${v.toInt() + 1}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ),
                            ),
                            barGroups: List.generate(weeks.length, (i) {
                              final w = weeks[i];
                              final congested = w['congested'] as bool;
                              return BarChartGroupData(
                                x: i,
                                barRods: [
                                  BarChartRodData(
                                    toY: (w['supply'] as double),
                                    color: congested
                                        ? AppColors.danger
                                        : AppColors.primary,
                                    width: 14,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  BarChartRodData(
                                    toY: (w['demand'] as double),
                                    color: AppColors.information.withValues(alpha: 0.45),
                                    width: 8,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ],
                              );
                            }),
                          ),
                        ),
                ),

                const SizedBox(height: 40),

                // 3. Saturation Detail & Harvest Synchronization
                const Text(
                  'Saturation Detail & Harvest Synchronization',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columns: const [
                        DataColumn(label: Text('Crop')),
                        DataColumn(label: Text('Supply (t)'), numeric: true),
                        DataColumn(label: Text('Demand (t)'), numeric: true),
                        DataColumn(label: Text('Surplus (t)'), numeric: true),
                        DataColumn(label: Text('Index'), numeric: true),
                        DataColumn(label: Text('Band')),
                        DataColumn(label: Text('Peak Date')),
                        DataColumn(label: Text('Synchronization Recommendation')),
                      ],
                      rows: data.cropSummaries.map((c) {
                        final band = c['band'] as String;
                        return DataRow(cells: [
                          DataCell(Text(c['name'].toString(),
                              style: const TextStyle(fontWeight: FontWeight.w600))),
                          DataCell(Text((c['supply'] as double).toStringAsFixed(1))),
                          DataCell(Text((c['demand'] as double).toStringAsFixed(1))),
                          DataCell(Text((c['surplus'] as double).toStringAsFixed(1))),
                          DataCell(
                              Text((c['saturation_index'] as double).toStringAsFixed(2))),
                          DataCell(Container(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: _bandColor(band).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(band,
                                style: TextStyle(
                                    color: _bandColor(band),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          )),
                          DataCell(Text(c['peak_date'].toString())),
                          DataCell(SizedBox(
                            width: 280,
                            child: Text(c['recommendation'].toString(),
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                          )),
                        ]);
                      }).toList(),
                    ),
                  ),
                ),

                const SizedBox(height: 40),

                // 4. Surplus Routing
                const Text(
                  'Surplus Routing to Market Channels',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: data.surplusRouting.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No market channels configured'),
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: const [
                              DataColumn(label: Text('Channel')),
                              DataColumn(label: Text('Type')),
                              DataColumn(label: Text('Eligible Crops')),
                              DataColumn(label: Text('Capacity (t)'), numeric: true),
                              DataColumn(label: Text('Price/kg'), numeric: true),
                              DataColumn(label: Text('Absorbable Surplus (t)'), numeric: true),
                            ],
                            rows: data.surplusRouting.map((r) {
                              final price = r['price_per_kg'] as double?;
                              return DataRow(cells: [
                                DataCell(Text(r['name'].toString(),
                                    style: const TextStyle(fontWeight: FontWeight.w600))),
                                DataCell(Text(r['type'].toString())),
                                DataCell(Text(r['eligible_crops'].toString())),
                                DataCell(Text(
                                    (r['capacity_tons'] as double).toStringAsFixed(1))),
                                DataCell(Text(
                                    price != null ? '₱${price.toStringAsFixed(2)}' : 'N/A')),
                                DataCell(Text(
                                    (r['absorbable_tons'] as double).toStringAsFixed(1))),
                              ]);
                            }).toList(),
                          ),
                        ),
                ),

                const SizedBox(height: 40),

                // 5. Barangay Breakdown Grid
                const Text(
                  'Barangay Crop Concentration Grid (tons)',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: data.barangays.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No barangay declarations yet'),
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: [
                              const DataColumn(label: Text('Barangay')),
                              ...data.cropIds.map((c) => DataColumn(
                                    label: Text(c),
                                    numeric: true,
                                  )),
                            ],
                            rows: data.barangays.map((b) {
                              return DataRow(cells: [
                                DataCell(Text(b,
                                    style: const TextStyle(fontWeight: FontWeight.w600))),
                                ...data.cropIds.map((c) {
                                  final val = data.barangayCropGrid[b]?[c] ?? 0.0;
                                  return DataCell(Text(val > 0 ? val.toStringAsFixed(1) : '-'));
                                }),
                              ]);
                            }).toList(),
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _kpiCard(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(color: AppColors.secondaryText, fontSize: 12)),
            const SizedBox(height: 8),
            Text(value,
                style: TextStyle(
                    fontSize: 24, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }

  Widget _alertChip(String title, String body, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text('$title: $body',
          style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
    );
  }
}
