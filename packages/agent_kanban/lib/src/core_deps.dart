/// Internal transitional barrel for the five core packages ([D-2012]).
/// Hides every moved symbol that a core barrel still exports, so kanban-local
/// definitions never collide with the still present core originals. This
/// library is NOT re-exported from lib/agent_kanban.dart; hides are removed
/// in WP-3B/WP-3C once the core originals are purged.
library;

export 'package:agent_wire/agent_wire.dart';
export 'package:agent_kernel/agent_kernel.dart';
export 'package:agent_domain/agent_domain.dart';
export 'package:agent_drivers/agent_drivers.dart';
export 'package:agent_runtime/agent_runtime.dart';
