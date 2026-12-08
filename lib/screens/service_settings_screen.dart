import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ConsultancyService {
  final String name;
  final String sacCode;

  const ConsultancyService({
    required this.name,
    required this.sacCode,
  });

  String toStorageString() => '$name|$sacCode';

  factory ConsultancyService.fromStorageString(String str) {
    final sep = str.lastIndexOf('|');
    if (sep > 0) {
      final name = str.substring(0, sep).trim();
      final sac = str.substring(sep + 1).trim();
      return ConsultancyService(
        name: name,
        sacCode: sac.isNotEmpty ? sac : defaultSacForService(name),
      );
    }
    final cleaned = str.trim();
    return ConsultancyService(
      name: cleaned,
      sacCode: defaultSacForService(cleaned),
    );
  }

  static String defaultSacForService(String serviceName) {
    final lower = serviceName.toLowerCase();
    if (lower.contains('accounting') || lower.contains('bookkeeping')) {
      return '998231';
    } else if (lower.contains('audit')) {
      return '998232';
    } else if (lower.contains('gst') ||
        lower.contains('income tax') ||
        lower.contains('itr') ||
        lower.contains('tds') ||
        lower.contains('tcs') ||
        lower.contains('tax')) {
      return '998233';
    } else if (lower.contains('pan') || lower.contains('tan')) {
      return '998239';
    } else if (lower.contains('epf') ||
        lower.contains('esi') ||
        lower.contains('consultancy') ||
        lower.contains('advisory') ||
        lower.contains('management')) {
      return '998311';
    } else if (lower.contains('msme') ||
        lower.contains('udyam') ||
        lower.contains('iec') ||
        lower.contains('import') ||
        lower.contains('export')) {
      return '998319';
    } else if (lower.contains('trademark') || lower.contains('patent')) {
      return '998399';
    } else if (lower.contains('company') ||
        lower.contains('llp') ||
        lower.contains('roc') ||
        lower.contains('incorporation')) {
      return '998211';
    }
    return '998233';
  }
}

class ServiceSettingsScreen extends StatefulWidget {
  const ServiceSettingsScreen({super.key});

  @override
  State<ServiceSettingsScreen> createState() => _ServiceSettingsScreenState();
}

class _ServiceSettingsScreenState extends State<ServiceSettingsScreen> {
  static const Color primaryRed = Color(0xFF0F172A);
  static const Color darkBlack = Color(0xFF0F172A);
  static const Color background = Color(0xFFF8FAFC);

  List<ConsultancyService> services = [];
  bool isLoading = true;

  static const List<ConsultancyService> defaultServices = [
    ConsultancyService(
      name: 'GST Monthly Filing (GSTR-1 & 3B)',
      sacCode: '998233',
    ),
    ConsultancyService(
      name: 'GST Registration',
      sacCode: '998233',
    ),
    ConsultancyService(
      name: 'GST Annual Return (GSTR-9 & 9C)',
      sacCode: '998233',
    ),
    ConsultancyService(
      name: 'Income Tax Return (ITR) Filing',
      sacCode: '998233',
    ),
    ConsultancyService(
      name: 'Accounting & Bookkeeping Services',
      sacCode: '998231',
    ),
    ConsultancyService(
      name: 'Tax Audit & Certification',
      sacCode: '998232',
    ),
    ConsultancyService(
      name: 'TDS / TCS Return Filing',
      sacCode: '998233',
    ),
    ConsultancyService(
      name: 'PAN & TAN Card Services',
      sacCode: '998239',
    ),
    ConsultancyService(
      name: 'EPF & ESI Monthly Compliance',
      sacCode: '998311',
    ),
    ConsultancyService(
      name: 'MSME / Udyam Registration',
      sacCode: '998319',
    ),
    ConsultancyService(
      name: 'Trademark & IP Registration',
      sacCode: '998399',
    ),
    ConsultancyService(
      name: 'Import Export Code (IEC) Registration',
      sacCode: '998319',
    ),
    ConsultancyService(
      name: 'Company / LLP Incorporation & ROC',
      sacCode: '998211',
    ),
    ConsultancyService(
      name: 'Business & Financial Consultancy',
      sacCode: '998311',
    ),
  ];

  @override
  void initState() {
    super.initState();
    loadServices();
  }

  Future<void> loadServices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedStrings = prefs.getStringList('consultancy_services');

      if (savedStrings == null) {
        services = List<ConsultancyService>.from(defaultServices);
        await saveServices();
      } else {
        services = savedStrings
            .map((s) => ConsultancyService.fromStorageString(s))
            .where((s) => s.name.isNotEmpty)
            .toList();
      }
    } catch (_) {
      services = List<ConsultancyService>.from(defaultServices);
    }

    if (!mounted) return;
    setState(() {
      isLoading = false;
    });
  }

  Future<bool> saveServices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final strings = services.map((s) => s.toStorageString()).toList();
      await prefs.setStringList('consultancy_services', strings);
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save services: $e')),
        );
      }
      return false;
    }
  }

  Future<void> addService() async {
    final nameController = TextEditingController();
    final sacController = TextEditingController(text: '998233');

    final result = await showDialog<ConsultancyService>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: const Text(
                'Add Master Service & SAC',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameController,
                      autofocus: true,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (text) {
                        setDialogState(() {
                          sacController.text =
                              ConsultancyService.defaultSacForService(text);
                        });
                      },
                      decoration: InputDecoration(
                        labelText: 'Service Name',
                        hintText: 'e.g. GST Audit or Income Tax Filing',
                        prefixIcon: const Icon(
                          Icons.business_center_outlined,
                          color: primaryRed,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: sacController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'SAC Code',
                        hintText: 'e.g. 998233',
                        prefixIcon: const Icon(
                          Icons.qr_code_2_rounded,
                          color: primaryRed,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Common SAC Codes:',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _sacChip('998233 (Tax)', () {
                          setDialogState(() => sacController.text = '998233');
                        }),
                        _sacChip('998231 (Accounts)', () {
                          setDialogState(() => sacController.text = '998231');
                        }),
                        _sacChip('998232 (Audit)', () {
                          setDialogState(() => sacController.text = '998232');
                        }),
                        _sacChip('998311 (Consultancy)', () {
                          setDialogState(() => sacController.text = '998311');
                        }),
                        _sacChip('998319 (Business Support)', () {
                          setDialogState(() => sacController.text = '998319');
                        }),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryRed,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    final name = nameController.text.trim();
                    final sac = sacController.text.trim().isNotEmpty
                        ? sacController.text.trim()
                        : '998233';
                    if (name.isNotEmpty) {
                      Navigator.pop(ctx, ConsultancyService(name: name, sacCode: sac));
                    }
                  },
                  child: const Text('Add Service'),
                ),
              ],
            );
          },
        );
      },
    );

    nameController.dispose();
    sacController.dispose();

    if (result == null) return;

    final alreadyExists = services.any(
      (s) => s.name.toLowerCase() == result.name.toLowerCase(),
    );

    if (alreadyExists) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This service name already exists')),
      );
      return;
    }

    if (!mounted) return;
    setState(() {
      services.add(result);
    });

    final saved = await saveServices();

    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Service and SAC code added successfully'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> editService(int index) async {
    final item = services[index];
    final nameController = TextEditingController(text: item.name);
    final sacController = TextEditingController(text: item.sacCode);

    final result = await showDialog<ConsultancyService>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: const Text(
                'Edit Service & SAC Code',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: 'Service Name',
                        prefixIcon: const Icon(
                          Icons.edit_outlined,
                          color: primaryRed,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: sacController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'SAC Code',
                        prefixIcon: const Icon(
                          Icons.qr_code_2_rounded,
                          color: primaryRed,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Common SAC Codes:',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _sacChip('998233 (Tax)', () {
                          setDialogState(() => sacController.text = '998233');
                        }),
                        _sacChip('998231 (Accounts)', () {
                          setDialogState(() => sacController.text = '998231');
                        }),
                        _sacChip('998232 (Audit)', () {
                          setDialogState(() => sacController.text = '998232');
                        }),
                        _sacChip('998311 (Consultancy)', () {
                          setDialogState(() => sacController.text = '998311');
                        }),
                        _sacChip('998319 (Business Support)', () {
                          setDialogState(() => sacController.text = '998319');
                        }),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryRed,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    final name = nameController.text.trim();
                    final sac = sacController.text.trim().isNotEmpty
                        ? sacController.text.trim()
                        : '998233';
                    if (name.isNotEmpty) {
                      Navigator.pop(ctx, ConsultancyService(name: name, sacCode: sac));
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

    nameController.dispose();
    sacController.dispose();

    if (result == null || !mounted) return;

    final duplicate = services.asMap().entries.any(
          (entry) =>
              entry.key != index &&
              entry.value.name.toLowerCase() == result.name.toLowerCase(),
        );
    if (duplicate) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This service name already exists')),
      );
      return;
    }

    setState(() {
      services[index] = result;
    });

    final saved = await saveServices();

    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Service updated successfully'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> deleteService(int index) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Service?'),
        content: Text('Are you sure you want to delete "${services[index].name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      services.removeAt(index);
    });

    final saved = await saveServices();

    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Service removed')),
    );
  }

  Future<void> restoreDefaults() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Default Services?'),
        content: const Text(
          'Your current services will be replaced with standard PS Tax Consultancy services and their official SAC codes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      services = List<ConsultancyService>.from(defaultServices);
    });

    final saved = await saveServices();

    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Default services and SAC codes restored'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Widget _sacChip(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: primaryRed.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: primaryRed.withValues(alpha: 0.2)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: primaryRed,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Master Services & SAC Codes',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: darkBlack,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Restore Defaults',
            icon: const Icon(Icons.restore_rounded),
            onPressed: restoreDefaults,
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator(color: primaryRed))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF090D16), Color(0xFF0F172A), Color(0xFF1E293B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                        ),
                        child: const Icon(Icons.qr_code_2_rounded, color: Colors.white, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'GST SAC Codes for Services',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'SAC codes are automatically included in customer invoice PDFs for tax compliance.',
                              style: TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'AVAILABLE SERVICES (${services.length})',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1,
                        color: Colors.black54,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: addService,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Service'),
                      style: TextButton.styleFrom(foregroundColor: primaryRed),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (int i = 0; i < services.length; i++)
                  _buildServiceCard(i, services[i]),
                const SizedBox(height: 30),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: primaryRed,
        foregroundColor: Colors.white,
        onPressed: addService,
        icon: const Icon(Icons.add),
        label: const Text('Add Service'),
      ),
    );
  }

  Widget _buildServiceCard(int index, ConsultancyService service) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: primaryRed.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.business_center_outlined, color: primaryRed, size: 22),
        ),
        title: Text(
          service.name,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: darkBlack,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Text(
                  'SAC: ${service.sacCode}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: primaryRed,
                  ),
                ),
              ),
            ],
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20, color: Colors.blueGrey),
              onPressed: () => editService(index),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
              onPressed: () => deleteService(index),
            ),
          ],
        ),
      ),
    );
  }
}
