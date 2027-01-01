// favorites_tab.dart — القنوات المفضلة.
import 'package:flutter/material.dart';

import 'ha_store.dart';
import 'theme.dart';
import 'widgets.dart';

class FavoritesTab extends StatelessWidget {
  const FavoritesTab({super.key, required this.store});
  final HaStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final list = store.favChannels;
        return Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text('المفضلة', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(30),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.favorite_border_rounded, color: kMuted, size: 56),
                            SizedBox(height: 12),
                            Text(
                              'لا توجد قنوات مفضلة بعد.\nاضغط مطوّلاً على أي قناة لإضافتها.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: kMuted, height: 1.7),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ChannelGridView(store: store, list: list),
            ),
          ],
        );
      },
    );
  }
}
