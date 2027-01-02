import 'dart:developer' as dev;

import 'package:flutter/material.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/core/packs.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/packs/pack_puzzle_list_screen.dart';

/// Grid of themed-pack tiles (phase 6c) — entry point pushed from the
/// Practice tab and from the Settings "Themed Packs" row.
///
/// Live packs show "won/count" progress and are tappable.
/// "coming_soon" packs are dimmed and not tappable.
class PackSelectorScreen extends StatefulWidget {
  const PackSelectorScreen({
    super.key,
    required this.lang,
    this.catalog,
  });

  final String lang;

  /// Optional [PackCatalog] override (used in tests). When null a default
  /// [PackCatalog] is constructed (production behaviour: network-first with
  /// bundled-asset fallback).
  final PackCatalog? catalog;

  @override
  State<PackSelectorScreen> createState() => _PackSelectorScreenState();
}

class _PackSelectorScreenState extends State<PackSelectorScreen> {
  late final PackCatalog _catalog;

  List<Pack> _packs = const [];
  Map<String, int> _progress = const {};
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _catalog = widget.catalog ?? PackCatalog();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await _catalog.fetch();
      final progress = <String, int>{};
      for (final pack in result.manifest.packs) {
        progress[pack.id] =
            await AppPersistence.instance.packProgress(pack.id, widget.lang);
      }
      if (mounted) {
        setState(() {
          _packs = result.manifest.packs;
          _progress = progress;
          _loading = false;
        });
      }
    } catch (e, stack) {
      // The error can name files and addresses: the debug log gets it, the player does not.
      dev.log('Pack list load failed: ${errorKind(e)}', name: 'PackSelectorScreen', stackTrace: stack);
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _retry() {
    setState(() {
      _failed = false;
      _loading = true;
    });
    return _load();
  }

  void _openPack(Pack pack) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PackPuzzleListScreen(pack: pack, lang: widget.lang),
      ),
    ).then((_) => _load()); // refresh progress after returning from play.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Themed Packs')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(WarmerSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          "Couldn't load the packs. Check your connection and try again.",
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: WarmerSpacing.lg),
                        FilledButton(onPressed: _retry, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : _packs.isEmpty
                  ? const Center(child: Text('No packs available yet.'))
                  : GridView.extent(
                      padding: const EdgeInsets.all(WarmerSpacing.lg),
                      // Responsive columns: ~2 on phones, more on wide
                      // viewports — keeps the quiet cards compact instead of
                      // stretching two tall columns across desktop widths.
                      maxCrossAxisExtent: 260,
                      childAspectRatio: 0.88,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      children: _packs.map(_buildTile).toList(),
                    ),
    );
  }

  Widget _buildTile(Pack pack) {
    final comingSoon = !pack.isLive;
    final won = _progress[pack.id] ?? 0;
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;

    return Opacity(
      opacity: comingSoon ? 0.55 : 1.0,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: comingSoon ? null : () => _openPack(pack),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.max,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [pack.accent, pack.accentDark],
                    ),
                  ),
                  child: Icon(pack.iconData, color: Colors.white, size: 24),
                ),
                const Spacer(),
                Text(
                  pack.titleFor(widget.lang),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: tokens.text1,
                      ),
                ),
                const SizedBox(height: WarmerSpacing.xs),
                Text(
                  pack.taglineFor(widget.lang),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: tokens.text2),
                ),
                const SizedBox(height: WarmerSpacing.sm),
                if (comingSoon)
                  const Chip(
                    label: Text('Coming soon'),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  Text(
                    '$won/${pack.count}',
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: tokens.text2),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
