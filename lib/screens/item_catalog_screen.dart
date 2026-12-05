import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../services/firestore_sync_service.dart';
import '../theme/app_theme.dart';

class ItemCatalogScreen extends StatefulWidget {
  final bool selectionMode;

  const ItemCatalogScreen({super.key, this.selectionMode = false});

  @override
  State<ItemCatalogScreen> createState() => _ItemCatalogScreenState();
}

class _ItemCatalogScreenState extends State<ItemCatalogScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  String _typeFilter = 'ALL';
  bool _isLoading = true;

  static const List<String> _units = [
    'Nos',
    'Filing',
    'Month',
    'Quarter',
    'Year',
    'Hour',
    'Audit',
    'Service',
  ];

  static const List<double> _gstRates = [0, 5, 12, 18, 28];

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final rows = await DatabaseHelper.instance.getCatalogItems(activeOnly: false);
      if (!mounted) return;
      setState(() {
        _items = rows;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load item catalog: $e')),
      );
    }
  }

  List<Map<String, dynamic>> get _filteredItems {
    final q = _searchController.text.trim().toLowerCase();
    return _items.where((item) {
      final type = (item['item_type'] ?? 'SERVICE').toString().toUpperCase();
      if (_typeFilter != 'ALL' && type != _typeFilter) return false;
      if (q.isEmpty) return true;
      final name = (item['name'] ?? '').toString().toLowerCase();
      final sac = (item['hsn_sac'] ?? '').toString().toLowerCase();
      final desc = (item['description'] ?? '').toString().toLowerCase();
      return name.contains(q) || sac.contains(q) || desc.contains(q);
    }).toList();
  }

  Future<void> _openItemEditor({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(
      text: (existing?['name'] ?? '').toString(),
    );
    final hsnCtrl = TextEditingController(
      text: (existing?['hsn_sac'] ?? '998233').toString(),
    );
    final rateVal = (existing?['rate'] as num?)?.toDouble();
    final rateCtrl = TextEditingController(
      text: rateVal != null
          ? (rateVal == rateVal.roundToDouble()
              ? rateVal.toStringAsFixed(0)
              : rateVal.toStringAsFixed(2))
          : '',
    );
    final descCtrl = TextEditingController(
      text: (existing?['description'] ?? '').toString(),
    );
    String itemType = (existing?['item_type'] ?? 'SERVICE').toString().toUpperCase();
    String unit = (existing?['unit'] ?? 'Filing').toString();
    if (!_units.contains(unit)) unit = _units.first;
    double gstPct = (existing?['gst_percent'] as num?)?.toDouble() ?? 18.0;
    if (!_gstRates.contains(gstPct)) gstPct = 18.0;
    String? modalError;
    bool isSaving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 18,
                right: 18,
                top: 18,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          existing == null
                              ? 'Add Service / Item'
                              : 'Edit Service / Item',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.obsidian,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx, false),
                        ),
                      ],
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.crimsonSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.crimsonBorder),
                        ),
                        child: Text(
                          modalError!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.crimson,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Service (SAC)')),
                            selected: itemType == 'SERVICE',
                            selectedColor: AppColors.obsidian,
                            labelStyle: TextStyle(
                              color: itemType == 'SERVICE'
                                  ? Colors.white
                                  : AppColors.obsidian,
                              fontWeight: FontWeight.w700,
                            ),
                            showCheckmark: false,
                            onSelected: (_) =>
                                setModalState(() => itemType = 'SERVICE'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Product / Good (HSN)')),
                            selected: itemType == 'PRODUCT',
                            selectedColor: AppColors.obsidian,
                            labelStyle: TextStyle(
                              color: itemType == 'PRODUCT'
                                  ? Colors.white
                                  : AppColors.obsidian,
                              fontWeight: FontWeight.w700,
                            ),
                            showCheckmark: false,
                            onSelected: (_) =>
                                setModalState(() => itemType = 'PRODUCT'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Item / Service Name *',
                        hintText: 'e.g. GST Monthly Return (GSTR-3B)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: rateCtrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Selling Rate (₹) *',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: hsnCtrl,
                            decoration: InputDecoration(
                              labelText: itemType == 'SERVICE' ? 'SAC Code' : 'HSN Code',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: unit,
                            decoration: const InputDecoration(labelText: 'Unit'),
                            items: _units
                                .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => unit = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<double>(
                            initialValue: gstPct,
                            decoration: const InputDecoration(labelText: 'Default GST %'),
                            items: _gstRates
                                .map(
                                  (g) => DropdownMenuItem(
                                    value: g,
                                    child: Text('${g.toStringAsFixed(0)}% GST'),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => gstPct = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Description / Scope (Optional)',
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.obsidian,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2),
                              )
                            : const Icon(Icons.check_rounded),
                        label: Text(
                          isSaving
                              ? 'Saving...'
                              : (existing == null ? 'Save to Catalog' : 'Update Item'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                final cleanName = nameCtrl.text.trim();
                                final rawRate = rateCtrl.text.trim();
                                final parsedRate = rawRate.isEmpty
                                    ? 0.0
                                    : double.tryParse(rawRate);
                                if (cleanName.isEmpty) {
                                  setModalState(() => modalError =
                                      'Please enter an item/service name.');
                                  return;
                                }
                                if (parsedRate == null || parsedRate < 0) {
                                  setModalState(() => modalError =
                                      'Enter a valid rate (0 or more).');
                                  return;
                                }

                                setModalState(() {
                                  modalError = null;
                                  isSaving = true;
                                });
                                try {
                                  final payload = {
                                    'name': cleanName,
                                    'item_type': itemType,
                                    'hsn_sac': hsnCtrl.text.trim().isEmpty
                                        ? '998233'
                                        : hsnCtrl.text.trim(),
                                    'unit': unit,
                                    'rate': parsedRate,
                                    'gst_percent': gstPct,
                                    'description': descCtrl.text.trim(),
                                    'is_active': 1,
                                  };
                                  if (existing == null) {
                                    await DatabaseHelper.instance
                                        .insertCatalogItem(payload);
                                  } else {
                                    final id =
                                        (existing['id'] as num?)?.toInt() ?? 0;
                                    if (id > 0) {
                                      await DatabaseHelper.instance
                                          .updateCatalogItem(id, payload);
                                    }
                                  }
                                  FirestoreSyncService.instance
                                      .triggerBackgroundSync();
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      isSaving = false;
                                      modalError = 'Failed to save item: $e';
                                    });
                                  }
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    nameCtrl.dispose();
    hsnCtrl.dispose();
    rateCtrl.dispose();
    descCtrl.dispose();

    if (saved == true) {
      await _loadItems();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    final id = (item['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Remove Catalog Item?'),
        content: Text('Delete "${item['name']}" from master catalog?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await DatabaseHelper.instance.deleteCatalogItem(id);
      await _loadItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _filteredItems;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.selectionMode ? 'Pick Item / Service' : 'Item & Service Catalog',
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
            Text(
              '${_items.length} Master Items • Rate, HSN/SAC & GST%',
              style: const TextStyle(fontSize: 10.5, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Add Item',
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: () => _openItemEditor(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.obsidian,
        foregroundColor: Colors.white,
        onPressed: () => _openItemEditor(),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Add Item / Service',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search by service name or HSN / SAC code...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final f in const [
                      ('ALL', 'All Items'),
                      ('SERVICE', 'Services'),
                      ('PRODUCT', 'Products'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            f.$2,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _typeFilter == f.$1
                                  ? Colors.white
                                  : AppColors.obsidian,
                            ),
                          ),
                          selected: _typeFilter == f.$1,
                          selectedColor: AppColors.obsidian,
                          backgroundColor: AppColors.divider,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(() => _typeFilter = f.$1),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : list.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.inventory_2_outlined,
                              size: 48,
                              color: AppColors.textMuted,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No matching items in catalog',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.obsidian,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () => _openItemEditor(),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add First Item'),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final item = list[i];
                          final name = (item['name'] ?? '').toString();
                          final type = (item['item_type'] ?? 'SERVICE')
                              .toString()
                              .toUpperCase();
                          final sac = (item['hsn_sac'] ?? '998233').toString();
                          final unit = (item['unit'] ?? 'Nos').toString();
                          final rate = (item['rate'] as num?)?.toDouble() ?? 0.0;
                          final gst =
                              (item['gst_percent'] as num?)?.toDouble() ?? 18.0;
                          final desc = (item['description'] ?? '').toString().trim();

                          return Material(
                            color: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: AppColors.border),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: widget.selectionMode
                                  ? () => Navigator.pop(context, item)
                                  : () => _openItemEditor(existing: item),
                              child: Padding(
                                padding: const EdgeInsets.all(13),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: type == 'PRODUCT'
                                            ? AppColors.sapphireSoft
                                            : AppColors.amberSoft,
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                      child: Icon(
                                        type == 'PRODUCT'
                                            ? Icons.inventory_2_outlined
                                            : Icons.design_services_rounded,
                                        color: type == 'PRODUCT'
                                            ? AppColors.sapphire
                                            : AppColors.amber,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            style: const TextStyle(
                                              fontSize: 13.8,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.obsidian,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            children: [
                                              _tagPill('HSN/SAC: $sac'),
                                              _tagPill('GST ${gst.toStringAsFixed(0)}%'),
                                              _tagPill('Per $unit'),
                                            ],
                                          ),
                                          if (desc.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              desc,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          rate == rate.roundToDouble()
                                              ? '₹${rate.toStringAsFixed(0)}'
                                              : '₹${rate.toStringAsFixed(2)}',
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w900,
                                            color: AppColors.obsidian,
                                          ),
                                        ),
                                        if (widget.selectionMode)
                                          const Padding(
                                            padding: EdgeInsets.only(top: 4),
                                            child: Text(
                                              'TAP TO ADD',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.emerald,
                                              ),
                                            ),
                                          )
                                        else
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                visualDensity: VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 18,
                                                  color: AppColors.textSecondary,
                                                ),
                                                onPressed: () =>
                                                    _openItemEditor(existing: item),
                                              ),
                                              IconButton(
                                                visualDensity: VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 18,
                                                  color: AppColors.crimson,
                                                ),
                                                onPressed: () => _deleteItem(item),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _tagPill(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.divider,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}
