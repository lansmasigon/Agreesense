import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../core/theme/app_colors.dart';

final logbookFarmersProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final supabase = ref.watch(supabaseClientProvider);
  final res = await supabase
      .from('profiles')
      .select('id, first_name, last_name, barangay, contact_number, rsbsa_number, verification, default_bagsakan_id, '
          'farms(total_area_ha, name, soil_type), '
          'crop_declarations(id, crop_id, variety, barangay, area_ha, planting_date, expected_harvest_date, created_at, status, expected_yield_kg, projected_price_per_kg, bagsakan_id, recorded_by), '
          'production_reports(declaration_id, actual_yield_kg, actual_price_per_kg, harvested_on, sold_to_channel, buyer_name, bagsakan_id, recorded_by), '
          'calamity_reports(type, affected_area_ha, estimated_loss_value, occurred_on, status)')
      .eq('role', 'farmer');

  return List<Map<String, dynamic>>.from(res as List);
});

class LogbookScreen extends ConsumerStatefulWidget {
  const LogbookScreen({super.key});

  @override
  ConsumerState<LogbookScreen> createState() => _LogbookScreenState();
}

class _LogbookScreenState extends ConsumerState<LogbookScreen> {
  String? _selectedFarmerId;

  Widget _buildDetailRow(String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: AppColors.primary, size: 18),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: AppColors.secondaryText, fontSize: 14)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: AppColors.text), maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          )
        ],
      ),
    );
  }

  String _formatDate(dynamic rawDate) {
    if (rawDate == null) return 'N/A';
    final date = DateTime.tryParse(rawDate.toString());
    if (date == null) return 'N/A';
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
    final month = months[date.month - 1];
    return '$month ${date.day}, ${date.year}';
  }

  Widget _buildSectionCard({required String title, required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.secondaryText,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 18),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final farmersAsync = ref.watch(logbookFarmersProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Farmer Logbook', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, letterSpacing: -1)),
            const SizedBox(height: 8),
            const Text('Comprehensive details and history of registered farmers.', style: TextStyle(fontSize: 16, color: AppColors.secondaryText)),
            const SizedBox(height: 48),

            farmersAsync.when(
              data: (farmers) {
                if (farmers.isEmpty) return const Text('No farmers found.');

                final selectedFarmer = _selectedFarmerId != null ? farmers.firstWhere((f) => f['id'] == _selectedFarmerId, orElse: () => farmers.first) : farmers.first;

                final farms = selectedFarmer['farms'] as List<dynamic>? ?? [];
                final cropDeclarations = List<Map<String, dynamic>>.from(selectedFarmer['crop_declarations'] as List<dynamic>? ?? []);
                final productionReports = List<Map<String, dynamic>>.from(selectedFarmer['production_reports'] as List<dynamic>? ?? []);

                double landArea = 0;
                for (final farm in farms) {
                  landArea += (farm['total_area_ha'] as num?)?.toDouble() ?? 0;
                }

                double areaPlanted = 0;
                for (final declaration in cropDeclarations) {
                  areaPlanted += (declaration['area_ha'] as num?)?.toDouble() ?? 0;
                }

                cropDeclarations.sort((a, b) {
                  final dateA = DateTime.tryParse((a['planting_date'] ?? a['created_at'] ?? '').toString()) ?? DateTime(2000);
                  final dateB = DateTime.tryParse((b['planting_date'] ?? b['created_at'] ?? '').toString()) ?? DateTime(2000);
                  return dateB.compareTo(dateA);
                });

                final latestDeclaration = cropDeclarations.isNotEmpty ? cropDeclarations.first : null;
                final latestDeclarationId = latestDeclaration?['id'];

                Map<String, dynamic>? matchedProduction;
                if (latestDeclarationId != null) {
                  for (final report in productionReports) {
                    if (report['declaration_id'] == latestDeclarationId) {
                      matchedProduction = report;
                      break;
                    }
                  }
                }

                final farmerName = '${selectedFarmer['first_name'] ?? ''} ${selectedFarmer['last_name'] ?? ''}'.trim();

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
                        fillColor: AppColors.card,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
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
                          label: "${f['first_name']} ${f['last_name']}".trim().isEmpty ? 'Unknown' : "${f['first_name']} ${f['last_name']}".trim(),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 32),

                    Column(
                      children: [
                        _buildSectionCard(
                          title: 'FARMER INFORMATION',
                          children: [
                            _buildDetailRow('Farmer Name', farmerName.isEmpty ? 'Unknown' : farmerName, Icons.person_outline),
                            _buildDetailRow('Barangay', selectedFarmer['barangay']?.toString() ?? 'N/A', Icons.location_on_outlined),
                            _buildDetailRow('Contact Number', selectedFarmer['contact_number']?.toString() ?? 'N/A', Icons.phone_outlined),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _buildSectionCard(
                          title: 'FARM INFORMATION',
                          children: [
                            _buildDetailRow('Land Area', '${landArea.toStringAsFixed(2)} ha', Icons.landscape_outlined),
                            _buildDetailRow('Area Planted', '${areaPlanted.toStringAsFixed(2)} ha', Icons.agriculture_outlined),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _buildSectionCard(
                          title: 'PLANTING SCHEDULE',
                          children: [
                            _buildDetailRow('Planting Date', _formatDate(latestDeclaration?['planting_date']), Icons.event_available_outlined),
                            _buildDetailRow('Harvest Date', _formatDate(latestDeclaration?['expected_harvest_date']), Icons.event_outlined),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _buildSectionCard(
                          title: 'PRODUCTION INFORMATION',
                          children: [
                            _buildDetailRow('Expected Yield', '${((latestDeclaration?['expected_yield_kg'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)} kg', Icons.inventory_2_outlined),
                            _buildDetailRow('Actual Yield', '${((matchedProduction?['actual_yield_kg'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)} kg', Icons.scale_outlined),
                            _buildDetailRow('Harvest Status', latestDeclaration?['status']?.toString() ?? 'N/A', Icons.flag_outlined),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _buildSectionCard(
                          title: 'VALIDATION INFORMATION',
                          children: [
                            _buildDetailRow('Validation Status', selectedFarmer['verification']?.toString() ?? 'N/A', Icons.verified_outlined),
                            _buildDetailRow('Validated By', 'N/A (field not available)', Icons.badge_outlined),
                            _buildDetailRow('Date Validated', 'N/A (field not available)', Icons.calendar_month_outlined),
                            _buildDetailRow('Remarks', 'N/A (field not available)', Icons.sticky_note_2_outlined),
                          ],
                        ),
                      ],
                    )
                  ],
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Text('Error loading logbook: $err'),
            )
          ],
        ),
      ),
    );
  }
}
