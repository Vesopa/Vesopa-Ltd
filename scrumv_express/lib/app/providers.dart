import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/store.dart';
import 'config.dart';

/// The build's venue and server. Overridden in tests.
final configProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment);

final apiProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(configProvider).apiBase));

final secretStoreProvider = Provider<SecretStore>((ref) => const DeviceSecretStore());
