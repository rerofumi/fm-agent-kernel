export 'package:agent_wire/agent_wire.dart' show McpEnvVar, McpServerSpec;

/// Normalized descriptor of a tool discovered from an MCP server (`tools/list`) ([D-318]).
class McpToolDescriptor {
  McpToolDescriptor({
    required this.serverName,
    required this.name,
    this.title,
    this.description,
    Map<String, dynamic> inputSchema = const <String, dynamic>{},
  }) : inputSchema = Map<String, dynamic>.unmodifiable(inputSchema);

  final String serverName;
  final String name;
  final String? title;
  final String? description;
  final Map<String, dynamic> inputSchema;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'serverName': serverName,
      'name': name,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      'inputSchema': inputSchema,
    };
  }
}

/// Structured outcome of an MCP `tools/call` invocation ([D-318], [D-319]).
class McpCallOutcome {
  McpCallOutcome({
    required this.serverName,
    required this.toolName,
    required this.isError,
    required this.contentText,
    List<Map<String, dynamic>> rawContent = const <Map<String, dynamic>>[],
    Map<String, dynamic>? structuredContent,
  }) : rawContent = List<Map<String, dynamic>>.unmodifiable(
         rawContent.map((e) => Map<String, dynamic>.unmodifiable(e)),
       ),
       structuredContent = structuredContent == null
           ? null
           : Map<String, dynamic>.unmodifiable(structuredContent);

  final String serverName;
  final String toolName;
  final bool isError;
  final String contentText;
  final List<Map<String, dynamic>> rawContent;
  final Map<String, dynamic>? structuredContent;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'server': serverName,
      'tool': toolName,
      'isError': isError,
      'content': contentText,
      'rawContent': rawContent,
      if (structuredContent != null) 'structuredContent': structuredContent,
    };
  }
}
