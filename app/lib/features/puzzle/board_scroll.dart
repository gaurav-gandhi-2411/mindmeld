import 'package:flutter/material.dart';
import 'package:mindmeld/core/design_tokens.dart';

/// The board: [header] (with the guess field) above the guess list.
///
/// While there is room, the header stays put and only the list scrolls. On a screen too short for
/// that (large text, the keyboard, the midnight bar) the header and the rows scroll as one page, so
/// the field can always be reached and no list inside the page catches the drag. The header is the
/// same element either way, so the field keeps focus when the room changes.
///
/// The list keeps its own place while the page scrolls as one, and returns to it when there is room
/// again. The page itself starts at the header, not at that place: what takes the room is most often
/// the keyboard, and the field being typed in has to stay in view.
class BoardScroll extends StatefulWidget {
  const BoardScroll({
    super.key,
    required this.header,
    required this.emptyState,
    required this.itemCount,
    required this.itemBuilder,
  });

  final List<Widget> header;

  /// Shown in place of the list; null when there are rows.
  final Widget? emptyState;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<BoardScroll> createState() => _BoardScrollState();
}

class _BoardScrollState extends State<BoardScroll> {
  /// This board's own, so that a board for another day does not open at this one's place.
  final _places = PageStorageBucket();

  @override
  Widget build(BuildContext context) => PageStorage(bucket: _places, child: _page(context));

  Widget _page(BuildContext context) {
    final BoardScroll(:header, :emptyState, :itemCount, :itemBuilder) = widget;
    const padding = EdgeInsets.symmetric(horizontal: WarmerSpacing.lg);
    // Less than one row's height is no window to read a list through.
    final minList = MediaQuery.textScalerOf(context).scale(kMinInteractiveDimension);
    return CustomScrollView(
      // Not primary: a page that fits must not take a drag, and the list keeps that role.
      primary: false,
      slivers: [
        SliverToBoxAdapter(child: Column(children: header)),
        if (emptyState != null)
          SliverFillRemaining(hasScrollBody: false, child: emptyState)
        else
          SliverLayoutBuilder(
            builder: (context, sliver) {
              final room = sliver.viewportMainAxisExtent - sliver.precedingScrollExtent;
              if (room < minList) {
                return SliverPadding(
                  padding: padding,
                  sliver: SliverList.builder(itemCount: itemCount, itemBuilder: itemBuilder),
                );
              }
              return SliverToBoxAdapter(
                child: SizedBox(
                  height: room,
                  child: ListView.builder(
                    key: const PageStorageKey<String>('board-rows'),
                    padding: padding,
                    itemCount: itemCount,
                    itemBuilder: itemBuilder,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
