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
    FirestoreSyncService.instance.syncEventNotifier.addListener(_onRemoteSync);
  }

  void _onRemoteSync() {
    if (mounted) _loadItems();
  }

  @override
  void dispose() {
    FirestoreSyncService.instance.syncEventNotifier
        .removeListener(_onRemoteSync);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      await DatabaseHelper.instance.syncConsultancyServicesWithCatalog();
      final rows = await DatabaseHelper.instance
          .getCatalogItems(activeOnly: widget.selectionMode);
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
      final trackStock = (item['track_stock'] as num?)?.toInt() == 1;
      final stockQty = (item['stock_qty'] as num?)?.toDouble() ?? 0.0;
      final lowAlert = (item['low_stock_alert'] as num?)?.toDouble() ?? 5.0;

      if (_typeFilter == 'LOW_STOCK') {
        if (!trackStock || stockQty > lowAlert) return false;
      } else if (_typeFilter != 'ALL' && type != _typeFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final name = (item['name'] ?? '').toString().toLowerCase();
      final sac = (item['hsn_sac'] ?? '').toString().toLowerCase();
      final desc = (item['description'] ?? '').toString().toLowerCase();
      return name.contains(q) || sac.contains(q) || desc.contains(q);
    }).toList();
  }

  List<Map<String, dynamic>> get _lowStockItems {
    return _items.where((item) {
      final track = (item['track_stock'] as num?)?.toInt() == 1;
      if (!track) return false;
      final qty = (item['stock_qty'] as num?)?.toDouble() ?? 0.0;
      final alert = (item['low_stock_alert'] as num?)?.toDouble() ?? 5.0;
      return qty <= alert;
    }).toList();
  }

  Future<void> _openStockAdjustSheet(Map<String, dynamic> item) async {
    final id = (item['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return;
    final currentStock = (item['stock_qty'] as num?)?.toDouble() ?? 0.0;
    final unit = (item['unit'] ?? 'Nos').toString();
    final qtyCtrl = TextEditingController(text: '1');
    bool isAdd = true;
    String? modalError;
    bool isSaving = false;

    final adjusted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Adjust Stock • ${item['name']}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(ctx).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Current Stock: ${currentStock == currentStock.roundToDouble() ? currentStock.toInt() : currentStock.toStringAsFixed(2)} $unit',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(ctx)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.65),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('+ Add Stock (In)')),
                          selected: isAdd,
                          selectedColor: AppColors.emerald,
                          backgroundColor: Theme.of(ctx).scaffoldBackgroundColor,
                          labelStyle: TextStyle(
                            color: isAdd
                                ? Colors.white
                                : Theme.of(ctx).colorScheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                          showCheckmark: false,
                          onSelected: (_) => setModalState(() => isAdd = true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('- Reduce (Out)')),
                          selected: !isAdd,
                          selectedColor: AppColors.crimson,
                          backgroundColor: Theme.of(ctx).scaffoldBackgroundColor,
                          labelStyle: TextStyle(
                            color: !isAdd
                                ? Colors.white
                                : Theme.of(ctx).colorScheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                          showCheckmark: false,
                          onSelected: (_) => setModalState(() => isAdd = false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Quantity ($unit)',
                      errorText: modalError,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          isAdd ? AppColors.emerald : AppColors.crimson,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(46),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            final val = double.tryParse(qtyCtrl.text.trim());
                            if (val == null || val <= 0) {
                              setModalState(() =>
                                  modalError = 'Enter a valid quantity > 0.');
                              return;
                            }
                            setModalState(() {
                              modalError = null;
                              isSaving = true;
                            });
                            try {
                              await DatabaseHelper.instance
                                  .adjustCatalogItemStock(
                                id,
                                isAdd ? val : -val,
                              );
                              FirestoreSyncService.instance
                                  .triggerBackgroundSync();
                              if (ctx.mounted) Navigator.pop(ctx, true);
                            } catch (e) {
                              if (ctx.mounted) {
                                setModalState(() {
                                  isSaving = false;
                                  modalError = 'Failed to adjust stock: $e';
                                });
                              }
                            }
                          },
                    icon: Icon(isAdd ? Icons.add_rounded : Icons.remove_rounded),
                    label: Text(
                      isAdd ? 'Add Stock In' : 'Reduce Stock Out',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    Future.delayed(const Duration(milliseconds: 350), qtyCtrl.dispose);
    if (adjusted == true) {
      await _loadItems();
    }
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
    final purchaseVal = (existing?['purchase_price'] as num?)?.toDouble() ?? 0.0;
    final purchaseCtrl = TextEditingController(
      text: purchaseVal > 0
          ? (purchaseVal == purchaseVal.roundToDouble()
              ? purchaseVal.toStringAsFixed(0)
              : purchaseVal.toStringAsFixed(2))
          : '',
    );
    final stockVal = (existing?['stock_qty'] as num?)?.toDouble() ?? 0.0;
    final stockCtrl = TextEditingController(
      text: stockVal == stockVal.roundToDouble()
          ? stockVal.toInt().toString()
          : stockVal.toStringAsFixed(2),
    );
    final lowAlertVal = (existing?['low_stock_alert'] as num?)?.toDouble() ?? 5.0;
    final lowAlertCtrl = TextEditingController(
      text: lowAlertVal == lowAlertVal.roundToDouble()
          ? lowAlertVal.toInt().toString()
          : lowAlertVal.toStringAsFixed(2),
    );
    final descCtrl = TextEditingController(
      text: (existing?['description'] ?? '').toString(),
    );
    String itemType = (existing?['item_type'] ?? 'SERVICE').toString().toUpperCase();
    bool trackStock = (existing?['track_stock'] as num?)?.toInt() == 1;
    String unit = (existing?['unit'] ?? 'Filing').toString().trim();
    if (unit.isEmpty) unit = _units.first;
    final unitOptions = <String>[
      ..._units,
      if (!_units.contains(unit)) unit,
    ];
    double gstPct = (existing?['gst_percent'] as num?)?.toDouble() ?? 18.0;
    final gstOptions = <double>[
      ..._gstRates,
      if (!_gstRates.contains(gstPct)) gstPct,
    ]..sort();
    String? modalError;
    bool isSaving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final sheetTheme = Theme.of(ctx);
            final onSurface = sheetTheme.colorScheme.onSurface;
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
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: onSurface,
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
                            backgroundColor: sheetTheme.scaffoldBackgroundColor,
                            labelStyle: TextStyle(
                              color: itemType == 'SERVICE'
                                  ? Colors.white
                                  : onSurface,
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
                            backgroundColor: sheetTheme.scaffoldBackgroundColor,
                            labelStyle: TextStyle(
                              color: itemType == 'PRODUCT'
                                  ? Colors.white
                                  : onSurface,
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
                            items: unitOptions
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
                            items: gstOptions
                                .map(
                                  (g) => DropdownMenuItem(
                                    value: g,
                                    child: Text(
                                      '${g == g.roundToDouble() ? g.toStringAsFixed(0) : g.toStringAsFixed(2)}% GST',
                                    ),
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
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: purchaseCtrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Purchase / Cost (₹)',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text(
                              'Track Stock',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            value: trackStock,
                            activeTrackColor: AppColors.obsidian,
                            onChanged: (v) =>
                                setModalState(() => trackStock = v),
                          ),
                        ),
                      ],
                    ),
                    if (trackStock) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: stockCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'Stock Qty ($unit)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: lowAlertCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Low Stock Alert',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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
                                  final purchaseText = purchaseCtrl.text.trim();
                                  final parsedPurchase = purchaseText.isEmpty
                                      ? 0.0
                                      : double.tryParse(purchaseText);
                                  if (parsedPurchase == null ||
                                      parsedPurchase < 0) {
                                    setModalState(() {
                                      isSaving = false;
                                      modalError =
                                          'Enter a valid non-negative purchase cost.';
                                    });
                                    return;
                                  }

                                  double parsedStock = 0.0;
                                  double parsedAlert = 5.0;
                                  if (trackStock) {
                                    final stText = stockCtrl.text.trim();
                                    final s = stText.isEmpty
                                        ? 0.0
                                        : double.tryParse(stText);
                                    final alText = lowAlertCtrl.text.trim();
                                    final al = alText.isEmpty
                                        ? 5.0
                                        : double.tryParse(alText);
                                    if (s == null ||
                                        s < 0 ||
                                        al == null ||
                                        al < 0) {
                                      setModalState(() {
                                        isSaving = false;
                                        modalError =
                                            'Enter valid non-negative stock & alert quantities.';
                                      });
                                      return;
                                    }
                                    parsedStock = s;
                                    parsedAlert = al;
                                  }

                                  final defaultHsn = itemType == 'SERVICE'
                                      ? '998233'
                                      : '';
                                  final payload = {
                                    'name': cleanName,
                                    'item_type': itemType,
                                    'hsn_sac': hsnCtrl.text.trim().isEmpty
                                        ? defaultHsn
                                        : hsnCtrl.text.trim(),
                                    'unit': unit,
                                    'rate': parsedRate,
                                    'purchase_price': parsedPurchase,
                                    'gst_percent': gstPct,
                                    'track_stock': trackStock ? 1 : 0,
                                    'stock_qty': parsedStock,
                                    'low_stock_alert': parsedAlert,
                                    'description': descCtrl.text.trim(),
                                    'is_active': 1,
                                  };
                                  if (existing == null) {
                                    await DatabaseHelper.instance
                                        .insertCatalogItem(payload);
                                  } else {
                                    final id =
                                        (existing['id'] as num?)?.toInt() ?? 0;
                                    if (id <= 0) {
                                      throw StateError('Invalid item ID.');
                                    }
                                    await DatabaseHelper.instance
                                        .updateCatalogItem(id, payload);
                                    final oldName =
                                        (existing['name'] ?? '').toString().trim();
                                    final oldType =
                                        (existing['item_type'] ?? 'SERVICE')
                                            .toString()
                                            .toUpperCase();
                                    if (oldType == 'SERVICE' &&
                                        oldName.isNotEmpty) {
                                      await DatabaseHelper.instance
                                          .syncRenamedServiceToPrefs(
                                        oldName: oldName,
                                        newName: itemType == 'SERVICE'
                                            ? cleanName
                                            : null,
                                        sacCode: payload['hsn_sac']?.toString() ??
                                            '998233',
                                      );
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

    Future.delayed(const Duration(milliseconds: 350), () {
      nameCtrl.dispose();
      hsnCtrl.dispose();
      rateCtrl.dispose();
      purchaseCtrl.dispose();
      stockCtrl.dispose();
      lowAlertCtrl.dispose();
      descCtrl.dispose();
    });

    if (saved == true) {
      await _loadItems();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    final canDel = await DatabaseHelper.instance.canActiveStaffDelete();
    if (!canDel) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Delete permission is restricted for this Staff role.'),
            backgroundColor: AppColors.crimson,
          ),
        );
      }
      return;
    }
    if (!mounted) return;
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
    if (confirmed != true || !mounted) return;
    try {
      final itemType = (item['item_type'] ?? 'SERVICE').toString().toUpperCase();
      final itemName = (item['name'] ?? '').toString().trim();
      if (itemType == 'SERVICE' && itemName.isNotEmpty) {
        await DatabaseHelper.instance.syncRenamedServiceToPrefs(
          oldName: itemName,
          newName: null,
        );
      }
      await DatabaseHelper.instance.deleteCatalogItem(id);
      FirestoreSyncService.instance.triggerBackgroundSync();
      await _loadItems();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to remove item: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _filteredItems;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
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
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final f in [
                        ('ALL', 'All Items'),
                        ('SERVICE', 'Services'),
                        ('PRODUCT', 'Products'),
                        (
                          'LOW_STOCK',
                          'Low Stock (${_lowStockItems.length})'
                        ),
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
                                    : (f.$1 == 'LOW_STOCK' &&
                                            _lowStockItems.isNotEmpty
                                        ? AppColors.crimson
                                        : AppColors.obsidian),
                              ),
                            ),
                            selected: _typeFilter == f.$1,
                            selectedColor: f.$1 == 'LOW_STOCK'
                                ? AppColors.crimson
                                : AppColors.obsidian,
                            backgroundColor: AppColors.divider,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) =>
                                setState(() => _typeFilter = f.$1),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_lowStockItems.isNotEmpty && _typeFilter != 'LOW_STOCK') ...[
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () => setState(() => _typeFilter = 'LOW_STOCK'),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppColors.crimsonSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.crimsonBorder),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              size: 16, color: AppColors.crimson),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${_lowStockItems.length} item(s) running low on stock — tap to view & restock',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.crimson,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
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
                          final purchasePrice =
                              (item['purchase_price'] as num?)?.toDouble() ?? 0.0;
                          final trackStock =
                              (item['track_stock'] as num?)?.toInt() == 1;
                          final stockQty =
                              (item['stock_qty'] as num?)?.toDouble() ?? 0.0;
                          final lowAlert =
                              (item['low_stock_alert'] as num?)?.toDouble() ?? 5.0;
                          final isLowStock = trackStock && stockQty <= lowAlert;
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
                                              if (purchasePrice > 0 && rate > 0)
                                                _tagPill(
                                                  'Margin ₹${(rate - purchasePrice).toStringAsFixed(0)}',
                                                ),
                                              if (trackStock)
                                                _stockPill(
                                                  'Stock: ${stockQty == stockQty.roundToDouble() ? stockQty.toInt() : stockQty.toStringAsFixed(1)} $unit',
                                                  isLow: isLowStock,
                                                ),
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
                                              if (trackStock)
                                                IconButton(
                                                  tooltip: 'Adjust Stock',
                                                  visualDensity: VisualDensity.compact,
                                                  icon: Icon(
                                                    Icons.exposure_rounded,
                                                    size: 18,
                                                    color: isLowStock
                                                        ? AppColors.crimson
                                                        : AppColors.emerald,
                                                  ),
                                                  onPressed: () =>
                                                      _openStockAdjustSheet(item),
                                                ),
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

  Widget _stockPill(String label, {required bool isLow}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isLow ? AppColors.crimsonSoft : AppColors.emeraldSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isLow ? AppColors.crimsonBorder : AppColors.emerald.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: isLow ? AppColors.crimson : AppColors.emerald,
        ),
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
