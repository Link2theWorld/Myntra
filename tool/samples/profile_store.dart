import 'package:fl_clash/common/secret_store.dart';

/// Releases from 4.5.0 on keep subscription links in the system's store.
SecretStore? profileStore() => profilePlatformSecretStore();
