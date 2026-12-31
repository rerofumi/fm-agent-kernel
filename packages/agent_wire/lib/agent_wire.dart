/// Engine-independent Pure-Dart NDJSON JSON-RPC 2.0 wire protocol, secret redactor,
/// and shared CLI/daemon utilities ([D-1316], [D-1317]).
library;

export 'src/acp_protocol_constants.dart';
export 'src/command_splitter.dart';
export 'src/json_rpc_peer.dart';
export 'src/mcp_server_spec.dart';
export 'src/product_version.dart';
export 'src/provider_url_arg_parser.dart';
export 'src/reasoning_effort_wire.dart';
export 'src/secret_redactor.dart';
export 'src/shared_daemon_launcher.dart';
export 'src/wire_async_mutex.dart';
export 'src/wire_config_options.dart';
export 'src/wire_json_params_reader.dart';
export 'src/workspace_mode_resolver.dart';

/// Package version marker.
const String agentWirePackageVersion = '0.1.0';
