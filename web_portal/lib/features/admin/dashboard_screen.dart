import 'dart:math' as math;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:syncfusion_flutter_maps/maps.dart';
import '../../providers/auth_provider.dart';
import '../../core/theme/app_colors.dart';

class DashboardStats {
  final double totalYieldTons;
  final double totalSoldTons;
  final double availableInventoryTons;
  final double avgMarketPrice;
  final double simulatedProductionTons;
  final double estimatedMarketAbsorptionTons;
  final double estimatedSurplusTons;
  final double estimatedSurplusRate;
  final int potentiallyAffectedFarmers;
  final int estimatedExposedFarmers;
  final String simulatedOversupplyStatus;
  final Color simulatedOversupplyStatusColor;
  
  final List<String> oversupplyCrops;
  final String oversupplyRiskLevel;
  final Color oversupplyRiskColor;
  final List<BarangayStats> barangayStats;
  final List<RecentActivity> recentActivities;
  final List<Map<String, dynamic>> harvestSimulations;
  final List<Map<String, dynamic>> historicalPrices;
  final List<Map<String, dynamic>> pendingDeclarationsList;
  final List<Map<String, dynamic>> cropProductionList;
  final List<String> farmersList;
  final Map<String, double> totalAreaByBarangay;

  DashboardStats({
    required this.totalYieldTons,
    required this.totalSoldTons,
    required this.availableInventoryTons,
    required this.avgMarketPrice,
    required this.simulatedProductionTons,
    required this.estimatedMarketAbsorptionTons,
    required this.estimatedSurplusTons,
    required this.estimatedSurplusRate,
    required this.potentiallyAffectedFarmers,
    required this.estimatedExposedFarmers,
    required this.simulatedOversupplyStatus,
    required this.simulatedOversupplyStatusColor,
    required this.oversupplyCrops,
    required this.oversupplyRiskLevel,
    required this.oversupplyRiskColor,
    required this.barangayStats,
    required this.recentActivities,
    required this.harvestSimulations,
    required this.historicalPrices,
    required this.pendingDeclarationsList,
    required this.cropProductionList,
    required this.farmersList,
    required this.totalAreaByBarangay,
  });
}

class BarangayStats {
  final String name;
  final int farmers;
  final double totalArea;
  final String topCrop;
  final Color riskColor;
  final List<String> allCropsPlanted;
  final int maxCropFarmers;
  final double saturationScore;
  final String saturationLevel;
  final Color saturationColor;
  final String description;

  int get farmerCount => farmers;
  double get totalAreaHa => totalArea;

  BarangayStats({
    required this.name,
    required this.farmers,
    required this.totalArea,
    required this.topCrop,
    required this.riskColor,
    required this.allCropsPlanted,
    required this.maxCropFarmers,
    required this.saturationScore,
    required this.saturationLevel,
    required this.saturationColor,
    required this.description,
  });
}

class RecentActivity {
  final String description;
  final String date;

  RecentActivity({required this.description, required this.date});
}

final dashboardStatsProvider = FutureProvider.autoDispose<DashboardStats>((ref) async {
  final supabase = ref.watch(supabaseClientProvider);

  String formatCropId(String id) {
    if (id.isEmpty) return id;
    return id[0].toUpperCase() + id.substring(1).replaceAll('_', ' ');
  }

  // 1. Available Harvest (Active Declarations)
  final harvestRes = await supabase
      .from('crop_declarations')
      .select('id, crop_id, area_ha, barangay, planting_date, expected_harvest_date, expected_yield_kg, farmer_id, profiles(first_name, last_name, id)')
      .eq('status', 'active')
      .order('expected_harvest_date', ascending: true);
      
  double availableInventoryTons = 0;
  
  // For harvest clustering
  Map<String, Map<String, dynamic>> harvestClusterMap = {}; // key: "YYYY-MM_CROP"

  final List<Map<String, dynamic>> pendingList = harvestRes.map((e) {
    final expectedYieldKg = (e['expected_yield_kg'] as num?)?.toDouble() ?? 0.0;
    availableInventoryTons += expectedYieldKg / 1000.0;
    
    final harvestDateStr = e['expected_harvest_date'] as String? ?? '';
    final monthKey = harvestDateStr.length >= 7 ? harvestDateStr.substring(0, 7) : 'Unknown';
    final cropId = e['crop_id'] as String? ?? 'unknown';
    
    final clusterKey = '${monthKey}_$cropId';
    if (!harvestClusterMap.containsKey(clusterKey)) {
      harvestClusterMap[clusterKey] = {
        'month': monthKey,
        'crop': formatCropId(cropId),
        'expectedYieldTons': 0.0,
        'farmers': <String>{},
      };
    }
    harvestClusterMap[clusterKey]!['expectedYieldTons'] += expectedYieldKg / 1000.0;
    harvestClusterMap[clusterKey]!['farmers'].add(e['farmer_id']);

    return {
      'farmer': e['profiles'] != null ? "${e['profiles']['first_name'] ?? ''} ${e['profiles']['last_name'] ?? ''}".trim() : 'Unknown',
      'crop': formatCropId(cropId),
      'planting_date': e['planting_date'] ?? '',
      'expected_harvest_date': e['expected_harvest_date'] ?? '',
      'area': e['area_ha'] ?? 0.0,
      'barangay': e['barangay'] ?? 'Unknown',
      'id': e['id']
    };
  }).toList();
  
  // 2. Total Sold and Historical Yield
  final reportsRes = await supabase.from('production_reports').select('actual_yield_kg, loss_kg, actual_price_per_kg');
  double totalSoldTons = 0;
  for(var r in reportsRes as List) {
    final act = (r['actual_yield_kg'] as num?)?.toDouble() ?? 0.0;
    totalSoldTons += act / 1000.0;
  }
  
  double totalYieldTons = totalSoldTons + availableInventoryTons;
  
  // 3. Market Prices
  final pricesRes = await supabase.from('market_prices').select('crop_id, price_per_kg, recorded_on').order('recorded_on', ascending: false).limit(20);
  double sumPrice = 0;
  int countPrice = 0;
  final List<Map<String, dynamic>> historicalPrices = [];
  
  for(var r in pricesRes as List) {
    final p = (r['price_per_kg'] as num?)?.toDouble() ?? 0.0;
    if (p > 0) {
      sumPrice += p;
      countPrice++;
    }
    historicalPrices.add({
      'crop': formatCropId(r['crop_id'] as String? ?? ''),
      'price': p,
      'date': r['recorded_on'] ?? ''
    });
  }
  final double avgMarketPrice = countPrice > 0 ? sumPrice / countPrice : 0.0;

  // Advisory Simulations
  final List<Map<String, dynamic>> harvestSimulations = [];
  for (var entry in harvestClusterMap.values) {
    final crop = entry['crop'];
    final yieldTons = entry['expectedYieldTons'] as double;
    final affectedFarmersCount = (entry['farmers'] as Set).length;
    
    if (yieldTons > 0) {
      // Very basic simulation mock
      double simulatedPrice = avgMarketPrice;
      String advisory = 'Normal market conditions.';
      if (yieldTons > 100) {
        simulatedPrice = avgMarketPrice * 0.7; // 30% price drop
        advisory = 'High risk of oversupply. Advise farmers to stagger harvest or secure forward contracts.';
      } else if (yieldTons > 50) {
        simulatedPrice = avgMarketPrice * 0.85; // 15% price drop
        advisory = 'Moderate volume. Recommend monitoring bagsakan centers to prevent gluts.';
      }
      
      harvestSimulations.add({
        'month': entry['month'],
        'crop': crop,
        'yieldTons': yieldTons,
        'simulatedPrice': simulatedPrice,
        'affectedFarmers': affectedFarmersCount,
        'advisory': advisory,
      });
    }
  }
  
  // Sort simulations by month
  harvestSimulations.sort((a, b) => a['month'].compareTo(b['month']));

  // Total area
  final areaRes = await supabase
      .from('crop_declarations')
      .select('area_ha, barangay')
      .eq('status', 'active');
  final Map<String, double> brgyAreaMap = {};
  for (var row in areaRes as List) {
    final area = (row['area_ha'] as num).toDouble();
    final brgy = row['barangay'] as String? ?? 'Unknown';
    brgyAreaMap[brgy] = (brgyAreaMap[brgy] ?? 0) + area;
  }

  // 3. Total farmers
  final farmersRes = await supabase.from('profiles').select('first_name, last_name, id').eq('role', 'farmer');
  final List<String> farmersList = farmersRes.map((e) => "${e['first_name'] ?? ''} ${e['last_name'] ?? ''}".trim().isEmpty ? 'Unknown' : "${e['first_name'] ?? ''} ${e['last_name'] ?? ''}".trim()).toList();

  // 5. Barangay stats for heatmap
  final brgyRes = await supabase
      .from('crop_declarations')
      .select('barangay, farmer_id, area_ha, crop_id')
      .eq('status', 'active');

  final Map<String, Set<String>> brgyFarmers = {};
  final Map<String, double> brgyArea = {};
  final Map<String, Map<String, int>> brgyCropsCount = {};
  final Map<String, Set<String>> cropToBarangays = {};

  for (var row in brgyRes as List) {
    final brgy = row['barangay'] as String? ?? 'Unknown';
    final farmerId = row['farmer_id'] as String;
    final area = (row['area_ha'] as num).toDouble();
    final cropId = row['crop_id'] as String? ?? 'unknown';
    final cropName = formatCropId(cropId);

    brgyFarmers.putIfAbsent(brgy, () => {}).add(farmerId);
    brgyArea[brgy] = (brgyArea[brgy] ?? 0) + area;
    brgyCropsCount.putIfAbsent(brgy, () => {});
    brgyCropsCount[brgy]![cropName] = (brgyCropsCount[brgy]![cropName] ?? 0) + 1;
    cropToBarangays.putIfAbsent(cropName, () => {}).add(brgy);
  }

  // 4. Oversupply crops logic
  String oversupplyRiskLevel = 'Low';
  Color oversupplyRiskColor = AppColors.information;
  List<String> oversupplyCrops = [];
  int maxBarangaysForCrop = 0;

  for (var entry in cropToBarangays.entries) {
    int count = entry.value.length;
    if (count > maxBarangaysForCrop) {
      maxBarangaysForCrop = count;
    }
  }

  if (maxBarangaysForCrop >= 7) {
    oversupplyRiskLevel = 'High';
    oversupplyRiskColor = AppColors.danger;
    oversupplyCrops = cropToBarangays.entries.where((e) => e.value.length >= 7).map((e) => e.key).toList();
  } else if (maxBarangaysForCrop >= 5) {
    oversupplyRiskLevel = 'Medium';
    oversupplyRiskColor = AppColors.warning;
    oversupplyCrops = cropToBarangays.entries.where((e) => e.value.length >= 5).map((e) => e.key).toList();
  } else {
    oversupplyRiskLevel = 'Low';
    oversupplyRiskColor = AppColors.primary;
    oversupplyCrops = ['None'];
  }

  final double simulatedProductionTons = totalYieldTons;
  final double historicalAbsorptionFactor = totalYieldTons > 0 ? (totalSoldTons / totalYieldTons) : 0.0;
  final double baselineAbsorptionFactor = oversupplyRiskLevel == 'High'
      ? 0.70
      : oversupplyRiskLevel == 'Medium'
          ? 0.82
          : 0.92;
  final double calibratedAbsorptionFactor = (
    (historicalAbsorptionFactor > 0 ? historicalAbsorptionFactor : baselineAbsorptionFactor) * 0.65
  ) + (baselineAbsorptionFactor * 0.35);
  final double estimatedMarketAbsorptionTons = simulatedProductionTons * calibratedAbsorptionFactor.clamp(0.55, 0.95).toDouble();
  final double estimatedSurplusTons = math.max(0.0, simulatedProductionTons - estimatedMarketAbsorptionTons);
  final double estimatedSurplusRate = simulatedProductionTons > 0 ? estimatedSurplusTons / simulatedProductionTons : 0.0;
  final int potentiallyAffectedFarmers = farmersList.length;
  final int estimatedExposedFarmers = potentiallyAffectedFarmers == 0
      ? 0
      : math.max(
          1,
          (potentiallyAffectedFarmers * (0.60 + (estimatedSurplusRate * 0.50))).round(),
        ).clamp(0, potentiallyAffectedFarmers).toInt();
  final String simulatedOversupplyStatus = estimatedSurplusRate >= 0.25
      ? 'High oversupply risk'
      : estimatedSurplusRate >= 0.12
          ? 'Moderate oversupply risk'
          : 'Low oversupply risk';
  final Color simulatedOversupplyStatusColor = estimatedSurplusRate >= 0.25
      ? AppColors.danger
      : estimatedSurplusRate >= 0.12
          ? AppColors.warning
          : AppColors.accent;

  const allBarangays = [
    "Adgao", "Ago", "Ambarihon", "Ayubo", "Bacan", "Bagunanay", "Badiang", 
    "Balicua", "Bantayanan", "Zone I", "Zone II", "Zone III", "Batga", 
    "Bato", "Bikil", "Boloc", "Bondoc", "Borong", "Buenavista", "Cadabdab", 
    "Daga-ay", "Desposorio", "Igdampog Norte", "Igdampog Sur", "Igpaho", 
    "Igtuble", "Ingay", "Isauan", "Jolason", "Jona", "La-ag", "Lanag Norte", 
    "Lanag Sur", "Male", "Mayang", "Molina", "Morcillas", "Nagba", 
    "Navillan", "Pinamacalan", "San Jose", "Sibucauan", "Singon", "Tabat", 
    "Tagpu-an", "Talento", "Teniente Benito", "Victoria"
  ];

  // Find max declared area across all barangays to compute relative saturation
  double maxBarangayArea = 0.0;
  for (final brgy in allBarangays) {
    final a = brgyArea[brgy] ?? 0.0;
    if (a > maxBarangayArea) {
      maxBarangayArea = a;
    }
  }

  final List<BarangayStats> barangayStats = [];
  for (final brgy in allBarangays) {
    String topCrop = 'None';
    int maxCount = 0;
    if (brgyCropsCount[brgy] != null) {
      for (final entry in brgyCropsCount[brgy]!.entries) {
        if (entry.value > maxCount) {
          maxCount = entry.value;
          topCrop = entry.key;
        }
      }
    }
    
    double area = brgyArea[brgy] ?? 0.0;
    int farmersCount = brgyFarmers[brgy]?.length ?? 0;
    List<String> cropsList = brgyCropsCount[brgy]?.keys.toList() ?? [];

    // Calculate saturation score (0.0 to 100.0%)
    double saturationPercent = 0.0;
    if (area > 0) {
      if (maxBarangayArea > 0) {
        saturationPercent = ((area / maxBarangayArea) * 100.0).clamp(1.0, 100.0);
      } else {
        saturationPercent = 20.0;
      }
    }

    // Determine saturation level, color (higher saturation = darker green), and description
    String satLevel;
    Color satColor;
    String descriptionText;

    if (area <= 0 || farmersCount == 0) {
      satLevel = 'No Activity';
      satColor = const Color(0xFFEEEEEE); // Neutral gray
      descriptionText = 'No active crop declarations currently recorded for Barangay $brgy. Planting saturation is 0%.';
    } else if (saturationPercent <= 25.0) {
      satLevel = 'Low';
      satColor = const Color(0xFF66BB6A); // Green - low saturation
      descriptionText = 'Barangay $brgy has $farmersCount farmer(s) cultivating ${area.toStringAsFixed(1)} ha. Minimal saturation with ample capacity for agricultural growth.';
    } else if (saturationPercent <= 50.0) {
      satLevel = 'Moderate';
      satColor = const Color(0xFFFFEB3B); // Yellow - moderate saturation
      descriptionText = 'Barangay $brgy has $farmersCount farmer(s) cultivating ${area.toStringAsFixed(1)} ha across ${cropsList.length} crop type(s). Moderate saturation with balanced agricultural output.';
    } else if (saturationPercent <= 75.0) {
      satLevel = 'High';
      satColor = const Color(0xFFFFA000); // Orange - high saturation
      descriptionText = 'Barangay $brgy has $farmersCount farmer(s) cultivating ${area.toStringAsFixed(1)} ha. High saturation with substantial crop density (${topCrop != 'None' ? 'predominantly $topCrop' : 'multiple crops'}).';
    } else {
      satLevel = 'Very High';
      satColor = const Color(0xFFE53935); // Red - very high saturation
      descriptionText = 'Barangay $brgy has $farmersCount farmer(s) cultivating ${area.toStringAsFixed(1)} ha. Peak planting saturation with elevated volume; monitor closely for oversupply risk.';
    }

    // Risk color aligns with saturation color
    Color rColor = satColor;

    barangayStats.add(BarangayStats(
      name: brgy,
      farmers: farmersCount,
      totalArea: area,
      topCrop: topCrop,
      riskColor: rColor,
      allCropsPlanted: cropsList,
      maxCropFarmers: maxCount,
      saturationScore: saturationPercent,
      saturationLevel: satLevel,
      saturationColor: satColor,
      description: descriptionText,
    ));
  }
  barangayStats.sort((a, b) => b.totalArea.compareTo(a.totalArea));

  // 6. Recent activities
  final recentRes = await supabase
      .from('crop_declarations')
      .select('status, created_at, profiles(first_name, last_name, id), crop_id')
      .order('created_at', ascending: false)
      .limit(8);
  
  final List<RecentActivity> recentActivities = [];
  for (var row in recentRes as List) {
    final profile = row['profiles'];
    String farmerName = 'Unknown Farmer';
    if (profile != null) {
      final fn = "${profile['first_name'] ?? ''} ${profile['last_name'] ?? ''}".trim();
      if (fn.isNotEmpty) farmerName = fn;
    }
    final cropId = row['crop_id'] as String? ?? 'unknown';
    final cropName = formatCropId(cropId);
    final status = row['status'];
    recentActivities.add(RecentActivity(
      description: '$farmerName submitted $cropName',
      date: 'Just now', // Dummy time formatting for design
    ));
  }

  return DashboardStats(
    totalYieldTons: totalYieldTons,
    totalSoldTons: totalSoldTons,
    availableInventoryTons: availableInventoryTons,
    avgMarketPrice: avgMarketPrice,
    simulatedProductionTons: simulatedProductionTons,
    estimatedMarketAbsorptionTons: estimatedMarketAbsorptionTons,
    estimatedSurplusTons: estimatedSurplusTons,
    estimatedSurplusRate: estimatedSurplusRate,
    potentiallyAffectedFarmers: potentiallyAffectedFarmers,
    estimatedExposedFarmers: estimatedExposedFarmers,
    simulatedOversupplyStatus: simulatedOversupplyStatus,
    simulatedOversupplyStatusColor: simulatedOversupplyStatusColor,
    oversupplyCrops: oversupplyCrops,
    oversupplyRiskLevel: oversupplyRiskLevel,
    oversupplyRiskColor: oversupplyRiskColor,
    barangayStats: barangayStats,
    recentActivities: recentActivities,
    harvestSimulations: harvestSimulations,
    historicalPrices: historicalPrices,
    pendingDeclarationsList: pendingList.take(6).toList(),
    cropProductionList: pendingList,
    farmersList: farmersList,
    totalAreaByBarangay: brgyAreaMap,
  );
});

final farmersTableProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final supabase = ref.watch(supabaseClientProvider);
  final res = await supabase
      .from('profiles')
      .select('id, first_name, last_name, barangay, contact_number, farms(total_area_ha), crop_declarations(crop_id, barangay, area_ha, created_at, status)')
      .eq('role', 'farmer');

  return List<Map<String, dynamic>>.from(res as List);
});

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String? _selectedPlantingCrop;
  String _plantingSearchQuery = '';
  Timer? _plantingSearchDebounce;

  @override
  void dispose() {
    _plantingSearchDebounce?.cancel();
    super.dispose();
  }
  BarangayStats? _selectedBarangay;
  String? _selectedFarmerId;
  String? _selectedOversupplyCrop;

  late MapZoomPanBehavior _zoomPanBehavior;

  @override
  void initState() {
    super.initState();
    _zoomPanBehavior = MapZoomPanBehavior(
      zoomLevel: 12,
      focalLatLng: const MapLatLng(10.826, 122.285), // Approximate center of Tubungan
      enableDoubleTapZooming: true,
      enableMouseWheelZooming: true,
      enablePinching: true,
    );
  }

  void _showDetailsDialog(BuildContext context, String title, List<String> items) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: AppColors.card,
          child: Container(
            width: 400,
            constraints: const BoxConstraints(maxHeight: 600),
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, letterSpacing: -0.5, color: AppColors.text))),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppColors.secondaryText),
                      onPressed: () => Navigator.of(context).pop(),
                    )
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: AppColors.border),
                const SizedBox(height: 16),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32.0),
                    child: Center(child: Text('No details available.', style: TextStyle(color: AppColors.secondaryText))),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(color: AppColors.border, height: 1),
                      itemBuilder: (context, index) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12.0),
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(items[index], style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w500)),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.background,
                      foregroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: AppColors.border)
                      ),
                      elevation: 0,
                    ),
                    child: const Text('Close Details', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                )
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAdvisoryCard(BuildContext context, Map<String, dynamic> sim, DashboardStats stats) {
    return InkWell(
      onTap: () => _showSimulationDetails(context, sim, stats),
      hoverColor: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8)),
                      child: Text(sim['month'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.text)),
                    ),
                    const SizedBox(width: 12),
                    Text(sim['crop'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.primary)),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: (sim['simulatedPrice'] < stats.avgMarketPrice ? AppColors.danger : AppColors.accent).withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
                  child: Text('₱${sim['simulatedPrice'].toStringAsFixed(2)} / kg', style: TextStyle(color: sim['simulatedPrice'] < stats.avgMarketPrice ? AppColors.danger : AppColors.accent, fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.monitor_weight_outlined, size: 16, color: AppColors.secondaryText),
                const SizedBox(width: 6),
                Text('${sim['yieldTons'].toStringAsFixed(1)} tons expected', style: const TextStyle(fontSize: 13, color: AppColors.text)),
                const SizedBox(width: 16),
                const Icon(Icons.people_alt_outlined, size: 16, color: AppColors.secondaryText),
                const SizedBox(width: 6),
                Text('${sim['affectedFarmers']} farmers harvesting', style: const TextStyle(fontSize: 13, color: AppColors.text)),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border)
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline, size: 16, color: AppColors.warning),
                  const SizedBox(width: 8),
                  Expanded(child: Text(sim['advisory'], style: const TextStyle(fontSize: 12, color: AppColors.secondaryText))),
                ],
              ),
            )
          ],
        ),
      ),
    );
  }

  void _showAllSimulations(BuildContext context, DashboardStats stats) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: AppColors.card,
          child: Container(
            width: 500,
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('All Supply Chain & Advisory', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))
                  ],
                ),
                const SizedBox(height: 24),
                if (stats.harvestSimulations.isEmpty)
                  const Text('No upcoming harvests.', style: TextStyle(color: AppColors.secondaryText)),
                Expanded(
                  child: ListView.builder(
                    itemCount: stats.harvestSimulations.length,
                    itemBuilder: (context, index) {
                      final sim = stats.harvestSimulations[index];
                      return _buildAdvisoryCard(context, sim, stats);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      }
    );
  }

  void _showSimulationDetails(BuildContext context, Map<String, dynamic> sim, DashboardStats stats) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: AppColors.card,
          child: Container(
            width: 400,
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('${sim['month']} - ${sim['crop']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))
                  ],
                ),
                const SizedBox(height: 24),
                _buildDetailRow(Icons.price_change_outlined, 'Simulated Price', '₱${sim['simulatedPrice'].toStringAsFixed(2)} / kg'),
                const SizedBox(height: 12),
                _buildDetailRow(Icons.monitor_weight_outlined, 'Expected Yield', '${sim['yieldTons'].toStringAsFixed(1)} tons'),
                const SizedBox(height: 12),
                _buildDetailRow(Icons.people_alt_outlined, 'Affected Farmers', '${sim['affectedFarmers']}'),
                const SizedBox(height: 24),
                const Text('Advisory', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(sim['advisory'], style: const TextStyle(fontSize: 14, color: AppColors.text, height: 1.5)),
                )
              ],
            ),
          ),
        );
      }
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppColors.primary),
        const SizedBox(width: 12),
        Text('$label:', style: const TextStyle(fontSize: 14, color: AppColors.secondaryText)),
        const SizedBox(width: 8),
        Expanded(child: Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(dashboardStatsProvider);
    final user = ref.watch(currentUserProvider);
    final firstName = user?['first_name'] ?? 'Admin';

    return statsAsync.when(
      data: (stats) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // HERO SECTION
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Good Morning, $firstName', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: AppColors.text, letterSpacing: -1)),
                      const SizedBox(height: 8),
                      const Text('Municipal Agriculture Office · Today\'s Summary', style: TextStyle(fontSize: 16, color: AppColors.secondaryText)),
                    ],
                  ),
                  Row(
                    children: [
                      _buildWeatherPill(Icons.wb_sunny_rounded, '32°C', 'Sunny'),
                      const SizedBox(width: 12),
                      _buildWeatherPill(Icons.water_drop_rounded, '12%', 'Rain Prob.'),
                      const SizedBox(width: 12),
                      _buildWeatherPill(Icons.eco_rounded, 'Wet', 'Season'),
                    ],
                  )
                ],
              ),
              const SizedBox(height: 48),

              // EXECUTIVE KPIs
              Row(
                children: [
                  Expanded(child: _buildHoverCard(
                    title: 'Total Yield (YTD)',
                    value: '${stats.totalYieldTons.toStringAsFixed(1)} t',
                    subtitle: 'Harvested & Expected',
                    valueColor: AppColors.primary,
                    onTap: () {}
                  )),
                  const SizedBox(width: 24),
                  Expanded(child: _buildHoverCard(
                    title: 'Total Sold',
                    value: '${stats.totalSoldTons.toStringAsFixed(1)} t',
                    subtitle: 'From production reports',
                    valueColor: AppColors.information,
                    onTap: () {}
                  )),
                  const SizedBox(width: 24),
                  Expanded(child: _buildHoverCard(
                    title: 'Available Inventory',
                    value: '${stats.availableInventoryTons.toStringAsFixed(1)} t',
                    subtitle: 'Expected harvest (left)',
                    valueColor: AppColors.warning,
                    onTap: () {}
                  )),
                  const SizedBox(width: 24),
                  Expanded(child: _buildHoverCard(
                    title: 'Avg Market Price',
                    value: '₱${stats.avgMarketPrice.toStringAsFixed(2)}',
                    subtitle: 'Per kg (Current)',
                    valueColor: AppColors.accent,
                    onTap: () {
                      final list = stats.historicalPrices.map((e) => '${e['crop']}: ₱${e['price']} on ${e['date']}').toList();
                      _showDetailsDialog(context, 'Latest Market Prices', list);
                    }
                  )),
                ],
              ),
              const SizedBox(height: 32),

              // SIMULATED OVERSUPPLY SCENARIO
              _buildOversupplyScenarioCard(context, stats),
              const SizedBox(height: 32),

              // CROPS TABLE PREVIEW
              _buildPlantingTableCard(context, stats),
              const SizedBox(height: 32),

              // HEATMAP SECTION
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 560,
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Barangay Heatmap',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Planting saturation distribution across Tubungan barangays (green to red indicates increasing saturation)',
                                style: TextStyle(
                                  color: AppColors.secondaryText,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Expanded(
                            child: SfMaps(
                              layers: [
                                MapShapeLayer(
                                  source: MapShapeSource.asset(
                                    'assets/TubunganBarangaysFiltered.geojson',
                                    shapeDataField: 'adm4_en',
                                    dataCount: stats.barangayStats.length,
                                    primaryValueMapper: (int index) => stats.barangayStats[index].name,
                                    shapeColorValueMapper: (int index) => stats.barangayStats[index].saturationScore,
                                    shapeColorMappers: const [
                                      MapColorMapper(
                                        from: -1.0,
                                        to: 0.0,
                                        color: Color(0xFFEEEEEE),
                                        text: '0% (No Activity)',
                                      ),
                                      MapColorMapper(
                                        from: 0.01,
                                        to: 25.0,
                                        color: Color(0xFF66BB6A),
                                        text: '1% - 25% (Low)',
                                      ),
                                      MapColorMapper(
                                        from: 25.01,
                                        to: 50.0,
                                        color: Color(0xFFFFEB3B),
                                        text: '26% - 50% (Moderate)',
                                      ),
                                      MapColorMapper(
                                        from: 50.01,
                                        to: 75.0,
                                        color: Color(0xFFFFA000),
                                        text: '51% - 75% (High)',
                                      ),
                                      MapColorMapper(
                                        from: 75.01,
                                        to: 1000.0,
                                        color: Color(0xFFE53935),
                                        text: '76% - 100% (Very High)',
                                      ),
                                    ],
                                  ),
                                  color: const Color(0xFFEEEEEE),
                                  strokeColor: Colors.white,
                                  strokeWidth: 1.0,
                                  zoomPanBehavior: _zoomPanBehavior,
                                  shapeTooltipBuilder: (BuildContext context, int index) {
                                    final brgy = stats.barangayStats[index];
                                    return Padding(
                                      padding: const EdgeInsets.all(12.0),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 280),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    brgy.name,
                                                    style: const TextStyle(
                                                      fontWeight: FontWeight.bold,
                                                      color: AppColors.text,
                                                      fontSize: 15,
                                                    ),
                                                  ),
                                                ),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                  decoration: BoxDecoration(
                                                    color: brgy.saturationColor.withValues(alpha: 0.2),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(
                                                      color: brgy.saturationLevel == 'No Activity'
                                                          ? AppColors.border
                                                          : brgy.saturationColor,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '${brgy.saturationLevel} (${brgy.saturationScore.toStringAsFixed(0)}%)',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                      color: brgy.saturationLevel == 'No Activity'
                                                          ? AppColors.secondaryText
                                                          : (brgy.saturationColor == const Color(0xFFC8E6C9)
                                                              ? const Color(0xFF2E7D32)
                                                              : brgy.saturationColor),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              brgy.description,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: AppColors.secondaryText,
                                                height: 1.35,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            const Divider(height: 1, color: AppColors.border),
                                            const SizedBox(height: 8),
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Text(
                                                  'Total Area: ${brgy.totalArea.toStringAsFixed(1)} ha',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.text,
                                                  ),
                                                ),
                                                Text(
                                                  'Farmers: ${brgy.farmers}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.text,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (brgy.topCrop != 'None') ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                'Top Crop: ${brgy.topCrop} (${brgy.maxCropFarmers} declarations)',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.primary,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                  tooltipSettings: const MapTooltipSettings(
                                    color: AppColors.card,
                                    strokeColor: AppColors.border,
                                    strokeWidth: 1,
                                  ),
                                  legend: const MapLegend(MapElement.shape),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 32),

              // MAP & QUEUE
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Baranggay Information (removed from the dashboard)
                  if (false)
                    Expanded(
                    flex: 5,
                    child: Container(
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Baranggay Information', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
                          const SizedBox(height: 24),
                          Builder(
                            builder: (context) {
                              final currentBarangay = _selectedBarangay ?? (stats.barangayStats.isNotEmpty ? stats.barangayStats.first : null);
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  DropdownButtonFormField<BarangayStats>(
                                    decoration: InputDecoration(
                                      labelText: 'Select Barangay',
                                      labelStyle: const TextStyle(color: AppColors.secondaryText),
                                      prefixIcon: const Icon(Icons.location_city_outlined, color: AppColors.primary),
                                      filled: true,
                                      fillColor: AppColors.background,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        borderSide: const BorderSide(color: AppColors.border),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        borderSide: const BorderSide(color: AppColors.border),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        borderSide: const BorderSide(color: AppColors.primary, width: 2),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                                    ),
                                    icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.primary),
                                    style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w600),
                                    dropdownColor: AppColors.card,
                                    borderRadius: BorderRadius.circular(16),
                                    value: currentBarangay,
                                    items: stats.barangayStats.map((brgy) {
                                      return DropdownMenuItem(
                                        value: brgy,
                                        child: Text(brgy.name),
                                      );
                                    }).toList(),
                                    onChanged: (val) {
                                      setState(() {
                                        _selectedBarangay = val;
                                      });
                                    },
                                  ),
                                  const SizedBox(height: 24),
                                  const Divider(),
                                  const SizedBox(height: 24),
                                  if (currentBarangay == null)
                                    const Center(child: Padding(
                                      padding: EdgeInsets.all(32.0),
                                      child: Text('No barangay data available.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.secondaryText)),
                                    ))
                                  else
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          key: ValueKey(currentBarangay.name),
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  _buildBrgyDetail('Farmers', '${currentBarangay.farmers}', Icons.people_outline),
                                                  _buildBrgyDetail('Total Area', '${currentBarangay.totalArea.toStringAsFixed(1)} ha', Icons.location_on_outlined),
                                                  _buildBrgyDetail('Saturation Level', '${currentBarangay.saturationLevel} (${currentBarangay.saturationScore.toStringAsFixed(0)}%)', Icons.layers_outlined),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 24),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  _buildBrgyDetail('Top Crop', currentBarangay.topCrop, Icons.eco_outlined),
                                                  _buildBrgyDetail('All Crops Planted', currentBarangay.allCropsPlanted.isEmpty ? 'None' : currentBarangay.allCropsPlanted.join(', '), Icons.list_alt_outlined),
                                                  _buildBrgyDetail('Yield Trend', 'Increasing', Icons.trending_up),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        Container(
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: currentBarangay.saturationColor.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: currentBarangay.saturationLevel == 'No Activity'
                                                  ? AppColors.border
                                                  : currentBarangay.saturationColor.withValues(alpha: 0.4),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.info_outline,
                                                size: 16,
                                                color: currentBarangay.saturationLevel == 'No Activity'
                                                    ? AppColors.secondaryText
                                                    : (currentBarangay.saturationColor == const Color(0xFFC8E6C9)
                                                        ? const Color(0xFF2E7D32)
                                                        : currentBarangay.saturationColor),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  currentBarangay.description,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: currentBarangay.saturationLevel == 'No Activity'
                                                        ? AppColors.secondaryText
                                                        : AppColors.text,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              );
                            }
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  
                  // Harvest Cluster & Advisory Queue
                  Expanded(
                    flex: 4,
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Supply Chain & Advisory', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
                            TextButton(
                              onPressed: () => _showAllSimulations(context, stats),
                              child: const Text('View All'),
                            )
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (stats.harvestSimulations.isEmpty)
                          const Padding(padding: EdgeInsets.all(32), child: Text('No upcoming harvests.', style: TextStyle(color: AppColors.secondaryText))),
                        ...stats.harvestSimulations.take(2).map((sim) => _buildAdvisoryCard(context, sim, stats))
                      ],
                    ),
                  )
                ],
              ),
              const SizedBox(height: 32),

              // BOTTOM ROW: Activity Timeline & Price Trends
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 1,
                    child: Container(
                      height: 400,
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Last Weekly Market Prices', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
                          const SizedBox(height: 24),
                          Expanded(
                            child: stats.historicalPrices.isEmpty
                            ? const Text('No market price data.', style: TextStyle(color: AppColors.secondaryText))
                            : ListView.builder(
                              itemCount: stats.historicalPrices.length,
                              itemBuilder: (context, index) {
                                final p = stats.historicalPrices[index];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 16.0),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(Icons.trending_up, size: 16, color: AppColors.primary),
                                          const SizedBox(width: 16),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(p['crop'], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                                              Text(p['date'].toString().split(' ').first, style: const TextStyle(fontSize: 12, color: AppColors.secondaryText)),
                                            ],
                                          ),
                                        ],
                                      ),
                                      Text('₱${p['price'].toStringAsFixed(2)} / kg', style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.text)),
                                    ],
                                  ),
                                );
                              }
                            ),
                          )
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    flex: 2,
                    child: Container(
                      height: 400,
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Upcoming Harvest Yield (Tons) by Barangay', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
                          const SizedBox(height: 32),
                          Expanded(
                            child: BarChart(
                              BarChartData(
                                alignment: BarChartAlignment.spaceAround,
                                borderData: FlBorderData(show: false),
                                gridData: const FlGridData(show: true, drawVerticalLine: false),
                                barGroups: stats.barangayStats.take(6).toList().asMap().entries.map((entry) {
                                  // Approximating yield from area (e.g. 5 tons per ha)
                                  final yieldEst = entry.value.totalArea * 5.0; 
                                  return BarChartGroupData(
                                    x: entry.key,
                                    barRods: [
                                      BarChartRodData(toY: yieldEst, color: AppColors.primary, width: 24, borderRadius: BorderRadius.circular(4)),
                                      BarChartRodData(toY: yieldEst * 1.2, color: AppColors.border, width: 24, borderRadius: BorderRadius.circular(4)),
                                    ],
                                  );
                                }).toList(),
                                titlesData: FlTitlesData(
                                  bottomTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      getTitlesWidget: (value, meta) {
                                        if (value.toInt() < stats.barangayStats.length) {
                                          return Padding(
                                            padding: const EdgeInsets.only(top: 8.0),
                                            child: Text(stats.barangayStats[value.toInt()].name, style: const TextStyle(fontSize: 11, color: AppColors.secondaryText)),
                                          );
                                        }
                                        return const Text('');
                                      },
                                    ),
                                  ),
                                  leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
                                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                ),
                              )
                            )
                          )
                        ],
                      ),
                    ),
                  )
                ],
              ),
              const SizedBox(height: 32),
              
              // Bottom charts (omitted farmers table)
            ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
      error: (err, stack) => Center(child: Text('Error: $err', style: const TextStyle(color: AppColors.danger))),
    );
  }

  Widget _buildFarmersTable() {
    final farmersAsync = ref.watch(farmersTableProvider);
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Registered Farmers Overview', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
          const SizedBox(height: 24),
          farmersAsync.when(
            data: (farmers) {
              if (farmers.isEmpty) return const Text('No farmers found.');
              
              final selectedFarmer = _selectedFarmerId != null ? farmers.firstWhere((f) => f['id'] == _selectedFarmerId, orElse: () => farmers.first) : farmers.first;
              
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Farmer Search Dropdown
                  DropdownMenu<String>(
                    initialSelection: selectedFarmer['id'] as String?,
                    width: 400,
                    enableFilter: true,
                    enableSearch: true,
                    leadingIcon: const Icon(Icons.search),
                    hintText: 'Search for a farmer...',
                    inputDecorationTheme: InputDecorationTheme(
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    onSelected: (String? val) {
                      if (val != null) {
                        setState(() => _selectedFarmerId = val);
                      }
                    },
                    dropdownMenuEntries: farmers.map<DropdownMenuEntry<String>>((f) {
                      return DropdownMenuEntry<String>(
                        value: f['id'] as String,
                        label: "${f['first_name'] ?? ''} ${f['last_name'] ?? ''}".trim().isEmpty ? 'Unknown' : "${f['first_name'] ?? ''} ${f['last_name'] ?? ''}".trim(),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  
                  // Main Content Area
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // LEFT: Farmer Information
                      Expanded(
                        flex: 1,
                        child: Container(
                          height: 450,
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 32,
                                backgroundColor: AppColors.primary.withOpacity(0.1),
                                child: Text(("${selectedFarmer['first_name'] ?? ''} ${selectedFarmer['last_name'] ?? ''}".trim().isEmpty ? 'U' : "${selectedFarmer['first_name'] ?? ''} ${selectedFarmer['last_name'] ?? ''}".trim())[0].toUpperCase(), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.primary)),
                              ),
                              const SizedBox(height: 16),
                              Text("${selectedFarmer['first_name'] ?? ''} ${selectedFarmer['last_name'] ?? ''}".trim().isEmpty ? 'Unknown' : "${selectedFarmer['first_name'] ?? ''} ${selectedFarmer['last_name'] ?? ''}".trim(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 24),
                              _buildBrgyDetail('Barangay', selectedFarmer['barangay'] ?? 'N/A', Icons.location_on_outlined),
                              _buildBrgyDetail('Contact', selectedFarmer['contact_number'] ?? 'N/A', Icons.phone_outlined),
                              Builder(
                                builder: (context) {
                                  final farms = selectedFarmer['farms'] as List<dynamic>? ?? [];
                                  double totalArea = 0;
                                  for (var f in farms) {
                                    totalArea += (f['total_area_ha'] as num?)?.toDouble() ?? 0;
                                  }
                                  return _buildBrgyDetail('Total Farm Area', '$totalArea ha', Icons.landscape_outlined);
                                }
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 24),
                      // RIGHT: Planted Crops List
                      Expanded(
                        flex: 2,
                        child: Container(
                          height: 450,
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('All Planted Crops', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 16),
                              Expanded(
                                child: Builder(
                                  builder: (context) {
                                    final cropsList = selectedFarmer['crop_declarations'] as List<dynamic>? ?? [];
                                    final crops = List<dynamic>.from(cropsList);
                                    crops.sort((a, b) {
                                      final dateA = DateTime.tryParse(a['created_at'].toString()) ?? DateTime(2000);
                                      final dateB = DateTime.tryParse(b['created_at'].toString()) ?? DateTime(2000);
                                      return dateB.compareTo(dateA); // Latest first
                                    });

                                    if (crops.isEmpty) return const Center(child: Text('No plantings recorded.', style: TextStyle(color: AppColors.secondaryText)));
                                    
                                    return ListView.builder(
                                      itemCount: crops.length,
                                      itemBuilder: (context, index) {
                                        final crop = crops[index];
                                        return Card(
                                          elevation: 0,
                                          color: AppColors.background,
                                          margin: const EdgeInsets.only(bottom: 12),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.border)),
                                          child: ListTile(
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                            leading: Container(
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(color: AppColors.primary.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
                                              child: const Icon(Icons.eco, color: AppColors.primary, size: 20),
                                            ),
                                            title: Text((crop['crop_id'] as String? ?? '').toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                            subtitle: Padding(
                                              padding: const EdgeInsets.only(top: 4.0),
                                              child: Text('${crop['barangay'] ?? 'N/A'} • ${crop['area_ha'] ?? 0} hectares'),
                                            ),
                                            trailing: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text((crop['status'] as String? ?? 'pending').toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: _getStatusColor(crop['status']))),
                                                const SizedBox(height: 4),
                                                Text(crop['created_at'] != null ? crop['created_at'].toString().split('T').first : '', style: const TextStyle(color: AppColors.secondaryText, fontSize: 12)),
                                              ],
                                            ),
                                          ),
                                        );
                                      }
                                    );
                                  }
                                )
                              )
                            ],
                          ),
                        ),
                      )
                    ],
                  )
                ],
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Text('Error loading farmers: $err'),
          )
        ],
      ),
    );
  }

  Color _getStatusColor(String? status) {
    if (status == 'active') return AppColors.primary;
    if (status == 'rejected') return AppColors.danger;
    if (status == 'baw_approved') return AppColors.information;
    return AppColors.warning;
  }

  Widget _buildBrgyDetail(String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: AppColors.primary, size: 20),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: AppColors.secondaryText, fontSize: 13)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppColors.text), maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          )
        ],
      ),
    );
  }

  Widget _buildWeatherPill(IconData icon, String value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.secondaryText),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(color: AppColors.secondaryText, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildOversupplyScenarioCard(BuildContext context, DashboardStats stats) {
    final cropScenarios = stats.harvestSimulations.map((sim) {
      final expectedProduction = (sim['yieldTons'] as num).toDouble();
      final absorptionFactor = expectedProduction > 100
          ? 0.70
          : expectedProduction > 50
              ? 0.85
              : 0.92;
      final estimatedAbsorption = expectedProduction * absorptionFactor;
      final estimatedSurplus = math.max(0.0, expectedProduction - estimatedAbsorption);
      final estimatedSurplusRate = expectedProduction > 0 ? estimatedSurplus / expectedProduction : 0.0;
      final riskColor = estimatedSurplusRate >= 0.25
          ? AppColors.danger
          : estimatedSurplusRate >= 0.12
              ? AppColors.warning
              : AppColors.accent;

      return {
        'crop': sim['crop'],
        'month': sim['month'],
        'expectedProduction': expectedProduction,
        'estimatedAbsorption': estimatedAbsorption,
        'estimatedSurplus': estimatedSurplus,
        'estimatedSurplusRate': estimatedSurplusRate,
        'riskColor': riskColor,
        'affectedFarmers': sim['affectedFarmers'],
        'advisory': sim['advisory'],
        'simulatedPrice': sim['simulatedPrice'],
      };
    }).toList();

    final cropOptions = cropScenarios
        .map((scenario) => scenario['crop'] as String)
        .toSet()
        .toList()
      ..sort();

    if (cropOptions.isNotEmpty && (_selectedOversupplyCrop == null || !cropOptions.contains(_selectedOversupplyCrop))) {
      _selectedOversupplyCrop = cropOptions.first;
    }

    final selectedCropScenarios = cropScenarios
        .where((scenario) => scenario['crop'] == _selectedOversupplyCrop)
        .toList();

    final selectedExpectedProduction = selectedCropScenarios.fold<double>(
      0,
      (sum, item) => sum + (item['expectedProduction'] as double),
    );
    final selectedEstimatedAbsorption = selectedCropScenarios.fold<double>(
      0,
      (sum, item) => sum + (item['estimatedAbsorption'] as double),
    );
    final selectedEstimatedSurplus = selectedCropScenarios.fold<double>(
      0,
      (sum, item) => sum + (item['estimatedSurplus'] as double),
    );
    final selectedSurplusRate = selectedExpectedProduction > 0
        ? selectedEstimatedSurplus / selectedExpectedProduction
        : 0.0;
    final selectedRiskColor = selectedSurplusRate >= 0.25
        ? AppColors.danger
        : selectedSurplusRate >= 0.12
            ? AppColors.warning
            : AppColors.accent;
    final selectedAffectedFarmers = selectedCropScenarios.fold<int>(
      0,
      (sum, item) => sum + ((item['affectedFarmers'] as num?)?.toInt() ?? 0),
    );
    final selectedAvgSimulatedPrice = selectedCropScenarios.isEmpty
        ? 0.0
        : selectedCropScenarios.fold<double>(
              0,
              (sum, item) => sum + ((item['simulatedPrice'] as num?)?.toDouble() ?? 0.0),
            ) /
            selectedCropScenarios.length;
    final selectedAdvisory = selectedCropScenarios.isEmpty
        ? 'No simulation data available for this crop.'
        : selectedCropScenarios
            .map((item) => item['advisory'] as String)
            .toSet()
            .join(' ');
    final selectedWindows = selectedCropScenarios
        .map((item) => item['month'] as String)
        .toSet()
        .toList()
      ..sort();
    final selectedWindowLabel = selectedWindows.isEmpty ? 'N/A' : selectedWindows.join(', ');

    final selectedRiskLabel = selectedSurplusRate >= 0.25
        ? 'High risk'
        : selectedSurplusRate >= 0.12
            ? 'Moderate risk'
            : 'Low risk';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.analytics_outlined, color: AppColors.primary),
                        const SizedBox(width: 10),
                        const Text('Simulated Oversupply Scenario by Crop', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Each crop is simulated against recent historical absorption and market behavior so the dashboard reflects crop-level risk instead of a single overall total.',
                      style: TextStyle(color: AppColors.secondaryText, fontSize: 14, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedOversupplyCrop,
                  decoration: InputDecoration(
                    labelText: 'Select Crop',
                    labelStyle: const TextStyle(color: AppColors.secondaryText),
                    prefixIcon: const Icon(Icons.filter_alt_outlined, color: AppColors.primary),
                    filled: true,
                    fillColor: AppColors.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.primary, width: 2),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  ),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.primary),
                  dropdownColor: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  items: cropOptions
                      .map((crop) => DropdownMenuItem<String>(
                            value: crop,
                            child: Text(crop),
                          ))
                      .toList(),
                  onChanged: (value) {
                    setState(() {
                      _selectedOversupplyCrop = value;
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (cropScenarios.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('No harvest data available for crop simulation.', style: TextStyle(color: AppColors.secondaryText)),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_selectedOversupplyCrop ?? 'Selected Crop', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.text)),
                            const SizedBox(height: 4),
                            Text('Harvest window: $selectedWindowLabel', style: const TextStyle(fontSize: 12, color: AppColors.secondaryText)),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: selectedRiskColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          selectedRiskLabel,
                          style: TextStyle(color: selectedRiskColor, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 20,
                    runSpacing: 10,
                    children: [
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Expected production', '${selectedExpectedProduction.toStringAsFixed(1)} t'),
                      ),
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Estimated absorption', '${selectedEstimatedAbsorption.toStringAsFixed(1)} t'),
                      ),
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Estimated surplus', '${selectedEstimatedSurplus.toStringAsFixed(1)} t'),
                      ),
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Surplus rate', '${(selectedSurplusRate * 100).toStringAsFixed(1)}%'),
                      ),
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Farmers exposed', '$selectedAffectedFarmers'),
                      ),
                      SizedBox(
                        width: 260,
                        child: _buildMiniMetric('Price signal (selected crop)', '₱${selectedAvgSimulatedPrice.toStringAsFixed(2)} / kg'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Builder(
                    builder: (context) {
                      final matchingPlantings = stats.cropProductionList
                          .where((p) => p['crop'] == _selectedOversupplyCrop)
                          .toList();
                      final barangaysPlanted = matchingPlantings
                          .map((p) => p['barangay'].toString())
                          .toSet()
                          .toList()
                        ..sort();
                      final farmersPlanted = matchingPlantings
                          .map((p) => p['farmer'].toString())
                          .where((f) => f.isNotEmpty)
                          .toSet()
                          .toList()
                        ..sort();

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildLimitedListMetric(context, 'Barangays planted', barangaysPlanted),
                          const SizedBox(height: 8),
                          _buildLimitedListMetric(context, 'Farmers planted', farmersPlanted),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: selectedRiskColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: selectedRiskColor.withValues(alpha: 0.2)),
                    ),
                    child: Text(selectedAdvisory, style: const TextStyle(fontSize: 12, color: AppColors.secondaryText, height: 1.5)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _formatDate(dynamic rawDate) {
    final parsed = DateTime.tryParse((rawDate ?? '').toString());
    if (parsed == null) return 'N/A';
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final month = months[parsed.month - 1];
    return '$month ${parsed.day}, ${parsed.year}';
  }

  Widget _buildPlantingTableCard(BuildContext context, DashboardStats stats) {
    final sortedRows = List<Map<String, dynamic>>.from(stats.cropProductionList)
      ..sort((a, b) {
        final dateA = DateTime.tryParse((a['planting_date'] ?? a['expected_harvest_date'] ?? '').toString()) ?? DateTime(1900);
        final dateB = DateTime.tryParse((b['planting_date'] ?? b['expected_harvest_date'] ?? '').toString()) ?? DateTime(1900);
        return dateB.compareTo(dateA);
      });
    final cropOptions = sortedRows
        .map((r) => (r['crop'] ?? '').toString())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final allRows = sortedRows.where((r) {
      final crop = (r['crop'] ?? '').toString();
      final matchesCrop = _selectedPlantingCrop == null || crop == _selectedPlantingCrop;
      final q = _plantingSearchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          crop.toLowerCase().contains(q) ||
          (r['farmer'] ?? '').toString().toLowerCase().contains(q) ||
          (r['barangay'] ?? '').toString().toLowerCase().contains(q) ||
          (r['planting_date'] ?? '').toString().toLowerCase().contains(q) ||
          (r['expected_harvest_date'] ?? '').toString().toLowerCase().contains(q);
      return matchesCrop && matchesSearch;
    }).toList();
    final previewRows = allRows.take(5).toList();

    Widget buildHeaderCell(String text, {int flex = 1}) {
      return Expanded(
        flex: flex,
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: AppColors.secondaryText,
            letterSpacing: 0.4,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    Widget buildDataCell(String text, {int flex = 1}) {
      return Expanded(
        flex: flex,
        child: Text(
          text,
          style: const TextStyle(fontSize: 13, color: AppColors.text, fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Crop Planting Schedule',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, letterSpacing: -0.5),
                ),
              ),
              TextButton(
                onPressed: allRows.isEmpty ? null : () => _showAllPlantingsDialog(context, allRows),
                child: const Text('See All'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Showing 5 records with crop, farmer, planting date, and expected harvest date.',
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              DropdownButton<String?>(
                value: cropOptions.contains(_selectedPlantingCrop) ? _selectedPlantingCrop : null,
                hint: const Text('All Crops'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('All Crops')),
                  ...cropOptions.map((c) => DropdownMenuItem<String?>(value: c, child: Text(c))),
                ],
                onChanged: (val) => setState(() => _selectedPlantingCrop = val),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search crop, farmer, or barangay.',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    _plantingSearchDebounce?.cancel();
                    _plantingSearchDebounce = Timer(
                      const Duration(seconds: 2),
                      () {
                        if (mounted) {
                          setState(() => _plantingSearchQuery = val);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                buildHeaderCell('Crops', flex: 2),
                const SizedBox(width: 12),
                buildHeaderCell('Farmer Name', flex: 3),
                const SizedBox(width: 12),
                buildHeaderCell('Planting Date', flex: 2),
                const SizedBox(width: 12),
                buildHeaderCell('Expected Harvest', flex: 2),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (previewRows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('No planting records available.', style: TextStyle(color: AppColors.secondaryText)),
            )
          else
            ...previewRows.map((row) {
              final crop = row['crop']?.toString() ?? 'Unknown';
              final farmer = row['farmer']?.toString().trim().isNotEmpty == true ? row['farmer'].toString() : 'Unknown';
              final plantingDate = _formatDate(row['planting_date']);
              final expectedHarvest = _formatDate(row['expected_harvest_date']);

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    buildDataCell(crop, flex: 2),
                    const SizedBox(width: 12),
                    buildDataCell(farmer, flex: 3),
                    const SizedBox(width: 12),
                    buildDataCell(plantingDate, flex: 2),
                    const SizedBox(width: 12),
                    buildDataCell(expectedHarvest, flex: 2),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  void _showAllPlantingsDialog(BuildContext context, List<Map<String, dynamic>> rows) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: AppColors.card,
          child: Container(
            width: 940,
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'All Crop Planting Records',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, letterSpacing: -0.4),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(color: AppColors.border),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Row(
                    children: [
                      Expanded(flex: 2, child: Text('Crops', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.secondaryText))),
                      SizedBox(width: 10),
                      Expanded(flex: 3, child: Text('Farmer Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.secondaryText))),
                      SizedBox(width: 10),
                      Expanded(flex: 2, child: Text('Planting Date', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.secondaryText))),
                      SizedBox(width: 10),
                      Expanded(flex: 2, child: Text('Expected Harvest', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.secondaryText))),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('No planting records available.', style: TextStyle(color: AppColors.secondaryText)))
                      : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final crop = row['crop']?.toString() ?? 'Unknown';
                            final farmer = row['farmer']?.toString().trim().isNotEmpty == true ? row['farmer'].toString() : 'Unknown';
                            final plantingDate = _formatDate(row['planting_date']);
                            final expectedHarvest = _formatDate(row['expected_harvest_date']);

                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Row(
                                children: [
                                  Expanded(flex: 2, child: Text(crop, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                                  const SizedBox(width: 10),
                                  Expanded(flex: 3, child: Text(farmer, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                                  const SizedBox(width: 10),
                                  Expanded(flex: 2, child: Text(plantingDate, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                                  const SizedBox(width: 10),
                                  Expanded(flex: 2, child: Text(expectedHarvest, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLimitedListMetric(BuildContext context, String label, List<String> items) {
    if (items.isEmpty) {
      return _buildMiniMetric(label, 'None');
    }

    final previewItems = items.take(5).toList();
    final remainingCount = items.length - previewItems.length;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: AppColors.secondaryText, fontSize: 12)),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              Text(previewItems.join(', '), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.text)),
              if (remainingCount > 0)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Tooltip(
                    message: 'View all $label',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _showDetailsDialog(context, 'All $label', items),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Text(
                          '+$remainingCount more',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.primary),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMiniMetric(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: AppColors.secondaryText, fontSize: 12)),
        Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.text)),
      ],
    );
  }

  Widget _buildHoverCard({required String title, required String value, required String subtitle, required Color valueColor, VoidCallback? onTap}) {
    return StatefulBuilder(
      builder: (context, setState) {
        bool isHovered = false;
        return MouseRegion(
          onEnter: (_) => setState(() => isHovered = true),
          onExit: (_) => setState(() => isHovered = false),
          cursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutQuart,
              padding: const EdgeInsets.all(32),
              transform: Matrix4.translationValues(0, isHovered ? -4 : 0, 0),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: isHovered ? AppColors.accent.withOpacity(0.5) : AppColors.border),
                boxShadow: isHovered ? [
                  BoxShadow(color: AppColors.primary.withOpacity(0.08), blurRadius: 32, offset: const Offset(0, 16))
                ] : [],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600, letterSpacing: 0.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 16),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, style: TextStyle(fontSize: 40, fontWeight: FontWeight.bold, color: valueColor, letterSpacing: -1.5)),
                  ),
                  const SizedBox(height: 8),
                  Text(subtitle, style: const TextStyle(fontSize: 14, color: AppColors.secondaryText), maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ),
        );
      }
    );
  }
}
