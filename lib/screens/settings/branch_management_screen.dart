import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/branch.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../services/database_service.dart';
import '../../config/theme.dart';
import '../../widgets/app_card.dart';

class BranchManagementScreen extends ConsumerWidget {
  const BranchManagementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branchState = ref.watch(branchProvider);
    final branches = branchState.branches;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Branch Management'),
        actions: [
          if (branches.length >= 2)
            TextButton.icon(
              onPressed: () => _showStockTransferDialog(context, ref, branches),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Stock Transfer'),
            ),
        ],
      ),
      body: branchState.isLoading
          ? const Center(child: CircularProgressIndicator())
          : branches.isEmpty
              ? _buildEmptyState(context, ref)
              : _buildBranchList(context, ref, branches),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showBranchDialog(context, ref),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, WidgetRef ref) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.account_tree_outlined, size: 64, color: AppTheme.textSecondary),
          const SizedBox(height: 16),
          const Text(
            'No Branches Found',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Add your business locations to get started.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: () => _showBranchDialog(context, ref),
            icon: const Icon(Icons.add),
            label: const Text('Add First Branch'),
          ),
        ],
      ),
    );
  }

  String _branchNameById(List<Branch> branches, int? id) {
    if (id == null) return 'Main Branch';
    for (final b in branches) {
      if (b.id == id) return b.name;
    }
    return 'Branch $id';
  }

  Widget _buildConnectionMapCard(List<Branch> branches) {
    // Collect distinct inventory pool IDs
    final Map<int, String> poolNames = {};
    for (final b in branches) {
      final poolId = b.sharesInventory
          ? (b.inventorySourceBranchId ?? b.id ?? 1)
          : (b.id ?? 1);
      poolNames.putIfAbsent(poolId, () => _branchNameById(branches, poolId));
    }
    final poolIds = poolNames.keys.toList();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.primaryGreen.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.hub_rounded, color: AppTheme.primaryGreen, size: 19),
              SizedBox(width: 8),
              Text(
                'Branch & Inventory Connection Graph',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 70.0 + (branches.length > poolIds.length ? branches.length : poolIds.length) * 62.0,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = constraints.maxHeight;

                // X columns: Owner (left) -> Branches (center) -> Inventory Pools (right)
                final ownerCenter = Offset(w * 0.13, h / 2);
                final branchX = w * 0.48;
                final poolX = w * 0.85;

                final branchCenters = <int, Offset>{};
                for (int i = 0; i < branches.length; i++) {
                  final bId = branches[i].id ?? (i + 1);
                  final y = (h / (branches.length + 1)) * (i + 1);
                  branchCenters[bId] = Offset(branchX, y);
                }

                final poolCenters = <int, Offset>{};
                for (int i = 0; i < poolIds.length; i++) {
                  final pId = poolIds[i];
                  final y = (h / (poolIds.length + 1)) * (i + 1);
                  poolCenters[pId] = Offset(poolX, y);
                }

                final edges = <_GraphEdge>[];
                for (int i = 0; i < branches.length; i++) {
                  final b = branches[i];
                  final bId = b.id ?? (i + 1);
                  final bCenter = branchCenters[bId]!;
                  edges.add(_GraphEdge(ownerCenter, bCenter, AppTheme.primaryGreen, false));

                  final poolId = b.sharesInventory
                      ? (b.inventorySourceBranchId ?? bId)
                      : bId;
                  final pCenter = poolCenters[poolId];
                  if (pCenter != null) {
                    edges.add(_GraphEdge(
                      bCenter,
                      pCenter,
                      b.sharesInventory ? Colors.amber : Colors.lightBlueAccent,
                      b.sharesInventory,
                    ));
                  }
                }

                return Stack(
                  children: [
                    CustomPaint(
                      size: Size(w, h),
                      painter: _ConnectionGraphPainter(edges),
                    ),
                    // Owner Node
                    Positioned(
                      left: ownerCenter.dx - 52,
                      top: ownerCenter.dy - 24,
                      child: _graphNode(
                        width: 104,
                        icon: Icons.admin_panel_settings_rounded,
                        label: 'Shop Owner',
                        sub: 'Full Access',
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                    // Branch Nodes
                    ...branches.asMap().entries.map((entry) {
                      final i = entry.key;
                      final b = entry.value;
                      final bId = b.id ?? (i + 1);
                      final c = branchCenters[bId]!;
                      return Positioned(
                        left: c.dx - 64,
                        top: c.dy - 24,
                        child: _graphNode(
                          width: 128,
                          icon: Icons.storefront_rounded,
                          label: b.name,
                          sub: b.billPrefix != null && b.billPrefix!.isNotEmpty
                              ? 'Bill: ${b.billPrefix}'
                              : 'Branch #$bId',
                          color: b.sharesInventory ? Colors.amber.shade700 : AppTheme.primaryBlue,
                        ),
                      );
                    }),
                    // Inventory Pool Nodes
                    ...poolIds.map((pId) {
                      final c = poolCenters[pId]!;
                      final sharedCount = branches.where((b) {
                        final target = b.sharesInventory
                            ? (b.inventorySourceBranchId ?? b.id ?? 1)
                            : (b.id ?? 1);
                        return target == pId;
                      }).length;
                      return Positioned(
                        left: c.dx - 62,
                        top: c.dy - 24,
                        child: _graphNode(
                          width: 124,
                          icon: Icons.inventory_2_rounded,
                          label: '${poolNames[pId]} Stock',
                          sub: sharedCount > 1 ? 'Shared ($sharedCount)' : 'Separate',
                          color: sharedCount > 1 ? Colors.amber : Colors.lightBlueAccent,
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(Icons.circle, size: 8, color: Colors.lightBlueAccent),
              SizedBox(width: 5),
              Text('Separate Stock', style: TextStyle(fontSize: 11)),
              SizedBox(width: 14),
              Icon(Icons.circle, size: 8, color: Colors.amber),
              SizedBox(width: 5),
              Text('Shared Stock Pool', style: TextStyle(fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _graphNode({
    required double width,
    required IconData icon,
    required String label,
    required String sub,
    required Color color,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF141B2D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.75), width: 1.3),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.18),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  sub,
                  style: TextStyle(fontSize: 9, color: color),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBranchList(BuildContext context, WidgetRef ref, List<Branch> branches) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: branches.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _buildConnectionMapCard(branches);
        }
        final branch = branches[index - 1];
        final isShared = branch.sharesInventory;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppCard(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: isShared ? Colors.amber.shade700 : AppTheme.primaryBlue,
                child: Icon(
                  isShared ? Icons.link_rounded : Icons.store,
                  color: Colors.white,
                ),
              ),
              title: Text(
                branch.name,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (branch.billPrefix != null && branch.billPrefix!.isNotEmpty)
                    Text('Bill Prefix: ${branch.billPrefix}'),
                  if (branch.address != null && branch.address!.isNotEmpty)
                    Text(branch.address!),
                  if (branch.phone != null && branch.phone!.isNotEmpty)
                    Text(branch.phone!),
                  Text(
                    isShared
                        ? 'Inventory: Shared with ${_branchNameById(branches, branch.inventorySourceBranchId)}'
                        : 'Inventory: Separate',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isShared ? Colors.amber.shade700 : AppTheme.primaryGreen,
                    ),
                  ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit, color: AppTheme.primaryBlue),
                    onPressed: () => _showBranchDialog(context, ref, branch: branch),
                  ),
                  if (branch.id != 1)
                    IconButton(
                      icon: const Icon(Icons.delete, color: AppTheme.errorRed),
                      onPressed: () => _showDeleteConfirmation(context, ref, branch),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showBranchDialog(BuildContext context, WidgetRef ref, {Branch? branch}) {
    final isEditing = branch != null;
    final allBranches = ref.read(branchProvider).branches;
    final nameController = TextEditingController(text: branch?.name);
    final addressController = TextEditingController(text: branch?.address);
    final phoneController = TextEditingController(text: branch?.phone);
    final prefixController = TextEditingController(
      text: branch?.billPrefix ?? (isEditing ? '' : 'B${allBranches.length + 1}-'),
    );

    final availableSourceBranches = allBranches
        .where((b) => b.id != null && b.id != branch?.id)
        .toList();

    bool shareInventory = branch?.sharesInventory ?? false;
    int? sharedSourceId = branch?.inventorySourceBranchId ??
        (availableSourceBranches.isNotEmpty ? availableSourceBranches.first.id : null);
    bool copyCatalog = true;
    final currentSelected = ref.read(branchProvider).selectedBranch;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(isEditing ? 'Edit Branch' : 'Add Branch'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Branch Name',
                    hintText: 'e.g. Town Branch',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: prefixController,
                  decoration: const InputDecoration(
                    labelText: 'Bill Prefix (Invoice Number)',
                    hintText: 'e.g. B2-',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: addressController,
                  decoration: const InputDecoration(
                    labelText: 'Bill Location / Address',
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneController,
                  decoration: const InputDecoration(
                    labelText: 'Branch Phone Number',
                  ),
                  keyboardType: TextInputType.phone,
                ),
                if (availableSourceBranches.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Inventory Mode',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Share Inventory with another Branch',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      shareInventory
                          ? 'දෙකම එකම stock pool එකක් share කරයි.'
                          : 'මේ branch එකට වෙනම stock manage වෙයි.',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    value: shareInventory,
                    onChanged: (v) => setDialogState(() => shareInventory = v),
                  ),
                  if (shareInventory)
                    DropdownButtonFormField<int>(
                      initialValue: sharedSourceId,
                      decoration: const InputDecoration(
                        labelText: 'Shared Inventory Source Branch',
                      ),
                      items: availableSourceBranches
                          .map(
                            (b) => DropdownMenuItem<int>(
                              value: b.id,
                              child: Text(b.name),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setDialogState(() => sharedSourceId = v),
                    ),
                  if (!isEditing && !shareInventory)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Copy products from ${currentSelected?.name ?? 'Main Branch'}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        copyCatalog
                            ? 'භාණ්ඩ නම්/මිල/barcode copy වෙයි (stock = 0).'
                            : 'හිස් (0 products) inventory එකක්.',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: copyCatalog,
                      onChanged: (v) => setDialogState(() => copyCatalog = v),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameController.text.trim().isEmpty) return;

                final newBranch = Branch(
                  id: branch?.id,
                  name: nameController.text.trim(),
                  address: addressController.text.trim(),
                  phone: phoneController.text.trim(),
                  billPrefix: prefixController.text.trim().isEmpty
                      ? null
                      : prefixController.text.trim(),
                  inventorySourceBranchId: shareInventory ? sharedSourceId : null,
                  createdAt: branch?.createdAt ?? DateTime.now(),
                  updatedAt: DateTime.now(),
                );

                if (isEditing) {
                  await ref.read(branchProvider.notifier).updateBranch(newBranch);
                } else {
                  await ref.read(branchProvider.notifier).addBranch(
                        newBranch,
                        copyInventory: !shareInventory && copyCatalog,
                        sourceBranchId: currentSelected?.id ?? 1,
                      );
                }

                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text(isEditing ? 'Update' : 'Add'),
            ),
          ],
        ),
      ),
    );
  }

  void _showStockTransferDialog(
    BuildContext context,
    WidgetRef ref,
    List<Branch> branches,
  ) {
    int fromBranchId = branches.first.id ?? 1;
    int toBranchId = branches.last.id ?? 1;
    if (fromBranchId == toBranchId && branches.length > 1) {
      toBranchId = branches[1].id ?? 1;
    }
    int? selectedProductId;
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();
    List<Product> sourceProducts = [];
    bool loading = true;
    String? errorMsg;

    Future<void> loadSourceProducts(
      StateSetter setDialogState,
      int branchId,
    ) async {
      setDialogState(() {
        loading = true;
        errorMsg = null;
      });
      final list = await DatabaseService.instance.getAllProducts(branchId);
      setDialogState(() {
        sourceProducts = list.where((p) => p.stock > 0).toList();
        selectedProductId =
            sourceProducts.isNotEmpty ? sourceProducts.first.id : null;
        loading = false;
      });
    }

    showDialog(
      context: context,
      builder: (dialogContext) {
        bool initialized = false;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            if (!initialized) {
              initialized = true;
              Future.microtask(() => loadSourceProducts(setDialogState, fromBranchId));
            }
            return AlertDialog(
              title: const Text('Stock Transfer Between Branches'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: fromBranchId,
                      decoration: const InputDecoration(labelText: 'From Branch'),
                      items: branches
                          .map((b) => DropdownMenuItem(value: b.id, child: Text(b.name)))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setDialogState(() => fromBranchId = v);
                        loadSourceProducts(setDialogState, v);
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      initialValue: toBranchId,
                      decoration: const InputDecoration(labelText: 'To Branch'),
                      items: branches
                          .map((b) => DropdownMenuItem(value: b.id, child: Text(b.name)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => toBranchId = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    if (loading)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(),
                      )
                    else if (sourceProducts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('No in-stock products in source branch.'),
                      )
                    else ...[
                      DropdownButtonFormField<int>(
                        initialValue: selectedProductId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Product'),
                        items: sourceProducts
                            .map(
                              (p) => DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  '${p.name} (${p.stock} ${p.unit})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setDialogState(() => selectedProductId = v),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Quantity to Transfer'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        decoration: const InputDecoration(labelText: 'Note (Optional)'),
                      ),
                    ],
                    if (errorMsg != null) ...[
                      const SizedBox(height: 10),
                      Text(errorMsg!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  onPressed: (loading || sourceProducts.isEmpty || selectedProductId == null)
                      ? null
                      : () async {
                          final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                          if (fromBranchId == toBranchId) {
                            setDialogState(() => errorMsg = 'Select two different branches.');
                            return;
                          }
                          if (qty <= 0) {
                            setDialogState(() => errorMsg = 'Enter a valid quantity > 0.');
                            return;
                          }
                          try {
                            await DatabaseService.instance.transferStockBetweenBranches(
                              fromBranchId: fromBranchId,
                              toBranchId: toBranchId,
                              sourceProductId: selectedProductId!,
                              quantity: qty,
                              notes: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                            );
                            if (dialogContext.mounted) Navigator.pop(dialogContext);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Stock transferred successfully!'),
                                  backgroundColor: AppTheme.primaryGreen,
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() => errorMsg = '$e');
                          }
                        },
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('Transfer'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showDeleteConfirmation(BuildContext context, WidgetRef ref, Branch branch) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Branch?'),
        content: Text(
          'Are you sure you want to delete "${branch.name}"? '
          'This will NOT delete the sales/stock associated with this branch, '
          'but you will no longer be able to select it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () async {
              await ref.read(branchProvider.notifier).deleteBranch(branch.id!);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

class _GraphEdge {
  final Offset from;
  final Offset to;
  final Color color;
  final bool dashed;

  const _GraphEdge(this.from, this.to, this.color, this.dashed);
}

class _ConnectionGraphPainter extends CustomPainter {
  final List<_GraphEdge> edges;
  const _ConnectionGraphPainter(this.edges);

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final paint = Paint()
        ..color = edge.color.withValues(alpha: 0.75)
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;

      final dx = (edge.to.dx - edge.from.dx) * 0.5;
      final path = Path()
        ..moveTo(edge.from.dx, edge.from.dy)
        ..cubicTo(
          edge.from.dx + dx,
          edge.from.dy,
          edge.to.dx - dx,
          edge.to.dy,
          edge.to.dx,
          edge.to.dy,
        );

      if (edge.dashed) {
        for (final metric in path.computeMetrics()) {
          double dist = 0;
          while (dist < metric.length) {
            final end = (dist + 6).clamp(0.0, metric.length);
            canvas.drawPath(metric.extractPath(dist, end), paint);
            dist += 11;
          }
        }
      } else {
        canvas.drawPath(path, paint);
      }

      // Endpoint dot
      canvas.drawCircle(
        edge.to,
        3.5,
        Paint()..color = edge.color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ConnectionGraphPainter oldDelegate) => true;
}
