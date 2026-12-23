import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../data/models/category_model.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/loading_widget.dart';
import '../../shared/widgets/station_card.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _sortAscending = false;
  String _selectedCity = 'All';

  final List<String> _cities = [
    'All',
    'Chennai',
    'Madurai',
    'Kodaikanal',
    'Sri Lanka',
    'United Kingdom',
    'Dubai',
    'Canada',
    'Global / Online',
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final categories = ref.watch(categoriesProvider).valueOrNull ?? StationCategory.defaultCategories;
    final selectedCategory = ref.watch(selectedCategoryProvider);
    final filteredAsync = ref.watch(filteredStationsProvider);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Search and Filter Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Explore Tamil Radio',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white),
                      onChanged: (val) {
                        ref.read(searchQueryProvider.notifier).state = val;
                      },
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppColors.cardBackground,
                        hintText: 'Search station, genre, or city...',
                        hintStyle: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 14,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: AppColors.neonHighlight,
                        ),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.clear,
                                  color: AppColors.textSecondary,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  ref.read(searchQueryProvider.notifier).state =
                                      '';
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(
                            color: AppColors.cardBorder,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(
                            color: AppColors.cardBorder,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(
                            color: AppColors.neonHighlight,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Horizontal Category Chips
              SizedBox(
                height: 42,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final cat = categories[index];
                    final isSelected = selectedCategory == cat.id;

                    return ChoiceChip(
                      selected: isSelected,
                      label: Text(cat.nameEn),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: isSelected
                            ? Colors.white
                            : AppColors.textSecondary,
                      ),
                      selectedColor: AppColors.primaryPurple,
                      backgroundColor: AppColors.cardBackground,
                      side: BorderSide(
                        color: isSelected
                            ? AppColors.neonHighlight
                            : AppColors.cardBorder,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      onSelected: (selected) {
                        if (selected) {
                          ref.read(selectedCategoryProvider.notifier).state =
                              cat.id;
                        }
                      },
                    );
                  },
                ),
              ),

              // Filter by City & Sort Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                child: Row(
                  children: [
                    // City Dropdown
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: AppColors.secondaryBackground,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedCity,
                          dropdownColor: AppColors.cardBackground,
                          icon: Icon(
                            Icons.arrow_drop_down,
                            color: AppColors.neonHighlight,
                          ),
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12,
                          ),
                          items: _cities.map((c) {
                            return DropdownMenuItem(value: c, child: Text(c));
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedCity = val;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    const Spacer(),

                    // Sort Alphabetically Button
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        setState(() {
                          _sortAscending = !_sortAscending;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _sortAscending ? Icons.sort_by_alpha : Icons.sort,
                              size: 18,
                              color: _sortAscending
                                  ? AppColors.neonHighlight
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _sortAscending ? 'A-Z Order' : 'Default Order',
                              style: TextStyle(
                                fontSize: 12,
                                color: _sortAscending
                                    ? AppColors.neonHighlight
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Station List
              Expanded(
                child: filteredAsync.when(
                  data: (stations) {
                    var list = stations;

                    // Filter by city if selected
                    if (_selectedCity != 'All') {
                      final cityFilter = _selectedCity.toLowerCase();
                      list = list.where((s) {
                        return s.location.toLowerCase().contains(cityFilter);
                      }).toList();
                    }

                    // Sort if requested
                    if (_sortAscending) {
                      list = [...list]
                        ..sort((a, b) => a.name.compareTo(b.name));
                    }

                    return RefreshIndicator(
                      color: AppColors.brightGold,
                      backgroundColor: AppColors.midnightPurple,
                      onRefresh: () async {
                        await Future.wait([
                          ref.refresh(allStationsProvider.future),
                          ref.refresh(categoriesProvider.future),
                          ref.read(brandConfigProvider).fetchRemoteConfig(),
                        ]);
                      },
                      child: list.isEmpty
                          ? LayoutBuilder(
                              builder: (context, constraints) =>
                                  SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                child: Container(
                                  constraints: BoxConstraints(
                                    minHeight: constraints.maxHeight,
                                  ),
                                  alignment: Alignment.center,
                                  padding: const EdgeInsets.all(32),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.search_off_rounded,
                                        size: 54,
                                        color: AppColors.textMuted,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        'No stations found',
                                        style: TextStyle(
                                          color: AppColors.textPrimary,
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Try searching for another station or change your filter.',
                                        style: TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 13,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                if (constraints.maxWidth >= 740) {
                                  final availableWidth =
                                      constraints.maxWidth - 40;
                                  final crossAxisCount =
                                      ((availableWidth + 14) / (196 + 14))
                                          .floor()
                                          .clamp(2, 12);
                                  final cellWidth =
                                      (availableWidth -
                                              (crossAxisCount - 1) * 14) /
                                          crossAxisCount;
                                  final mainAxisExtent =
                                      (cellWidth + 80).clamp(276.0, 340.0);
                                  return GridView.builder(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      10,
                                      20,
                                      100,
                                    ),
                                    physics: const AlwaysScrollableScrollPhysics(
                                      parent: BouncingScrollPhysics(),
                                    ),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: crossAxisCount,
                                      mainAxisExtent: mainAxisExtent,
                                      crossAxisSpacing: 14,
                                      mainAxisSpacing: 14,
                                    ),
                                    itemCount: list.length,
                                    itemBuilder: (context, index) {
                                      final station = list[index];
                                      return StationCard(
                                        station: station,
                                        onTap: () {
                                          final player = ref.read(
                                            radioPlayerServiceProvider,
                                          );
                                          if (player.state.currentStation?.id ==
                                              station.id) {
                                            player.togglePlayPause();
                                          } else {
                                            player.playStation(station);
                                          }
                                        },
                                      );
                                    },
                                  );
                                }

                                return ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    10,
                                    20,
                                    100,
                                  ),
                                  physics: const AlwaysScrollableScrollPhysics(
                                    parent: BouncingScrollPhysics(),
                                  ),
                                  itemCount: list.length,
                                  itemBuilder: (context, index) {
                                    final station = list[index];
                                    return StationCard(
                                      station: station,
                                      isHorizontal: true,
                                      onTap: () {
                                        final player = ref.read(
                                          radioPlayerServiceProvider,
                                        );
                                        if (player.state.currentStation?.id ==
                                            station.id) {
                                          player.togglePlayPause();
                                        } else {
                                          player.playStation(station);
                                        }
                                      },
                                    );
                                  },
                                );
                              },
                            ),
                    );
                  },
                  loading: () =>
                      const LoadingWidget(message: 'Searching stations...'),
                  error: (err, _) => AppErrorWidget(
                    message: 'Error loading stations: $err',
                    onRetry: () => ref.refresh(allStationsProvider),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
