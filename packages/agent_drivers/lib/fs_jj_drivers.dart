/// HostFS (Read-Only + CAS Write), persistent board store, and serialized Jujutsu (`jj`) CoW transaction drivers ([D-011]..[D-015], [D-802], [D-805], [D-813], [D-903], [D-905]).
library;

export 'src/board/board_card_markdown_codec.dart';
export 'src/board/board_card_store.dart';
export 'src/context/execution_roots_resolver.dart';
export 'src/context/persona_context_loader.dart';
export 'src/context/project_rules_loader.dart';
export 'src/fs/host_fs_driver.dart';
export 'src/jj/jj_driver.dart';
export 'src/jj/jj_repository_identity.dart';
export 'src/jj/jj_repository_lock_registry.dart';
export 'src/jj/jj_workspace_ops.dart';
export 'src/memory/workspace_page_freshness_checker.dart';
