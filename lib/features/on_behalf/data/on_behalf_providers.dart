import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database.dart';
import '../../../data/providers.dart';
import 'on_behalf.dart';

final onBehalfPurchasesProvider = StreamProvider<List<OnBehalfPurchaseRow>>((
  ref,
) {
  return ref.watch(databaseProvider).watchOnBehalfPurchases();
});
