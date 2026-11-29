/// HostFS (Read-Only + CAS Write) and serialized Jujutsu (`jj`) CoW transaction drivers ([D-011]..[D-015], [D-802], [D-805], [D-813]).
library;

export 'src/context/execution_roots_resolver.dart';
export 'src/context/persona_context_loader.dart';
export 'src/context/project_rules_loader.dart';
export 'src/fs/host_fs_driver.dart';
export 'src/jj/jj_driver.dart';
export 'src/jj/jj_repository_identity.dart';
export 'src/jj/jj_repository_lock_registry.dart';
export 'src/jj/jj_workspace_ops.dart';
export 'src/memory/workspace_page_freshness_checker.dart';
