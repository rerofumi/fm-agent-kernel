import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';

Future<void> main(List<String> args) async {
  final runner = KanbanCliRunner();
  exitCode = await runner.run(args);
}
