import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';
import 'context_inspect_rpc_handlers.dart';
import 'persona_rpc_handlers.dart';
import 'skills_rpc_handlers.dart';

/// Facade module for context inspection/reload, core skills listing, and
/// persona management RPCs ([D-1311], [D-1921], [D-2510]).
///
/// The 5 autonomous growth RPCs (`reflect`, `growth_status`, `growth_timeline`,
/// `growth_revert`, `skill_promote_shared`) are registered by the Ring 1
/// `GrowthSystemService` when mounted.
class ContextGrowthRpcHandlers implements AcpRpcModule {
  factory ContextGrowthRpcHandlers(AcpServerHost host) {
    final contextInspect = ContextInspectRpcHandlers(host);
    final skills = SkillsRpcHandlers(
      host,
      contextInspect: contextInspect,
    );
    final persona = PersonaRpcHandlers(host);
    return ContextGrowthRpcHandlers._(
      host,
      contextInspect: contextInspect,
      skills: skills,
      persona: persona,
    );
  }

  const ContextGrowthRpcHandlers._(
    this.host, {
    required ContextInspectRpcHandlers contextInspect,
    required SkillsRpcHandlers skills,
    required PersonaRpcHandlers persona,
  })  : _contextInspect = contextInspect,
        _skills = skills,
        _persona = persona;

  final AcpServerHost host;
  final ContextInspectRpcHandlers _contextInspect;
  final SkillsRpcHandlers _skills;
  final PersonaRpcHandlers _persona;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.contextInspect, onContextInspect);
    router.registerRequest(AcpMethods.contextReload, onContextReload);
    router.registerRequest(AcpMethods.skillsList, onSkillsList);
    router.registerRequest(AcpMethods.personaList, onPersonaList);
    router.registerRequest(AcpMethods.personaInspect, onPersonaInspect);
    router.registerRequest(AcpMethods.personaCreate, onPersonaCreate);
    router.registerRequest(AcpMethods.personaUpdate, onPersonaUpdate);
    router.registerRequest(AcpMethods.personaDelete, onPersonaDelete);
  }

  Future<Map<String, dynamic>> onContextInspect(Map<String, dynamic> params) =>
      _contextInspect.onContextInspect(params);

  Future<Map<String, dynamic>> onContextReload(Map<String, dynamic> params) =>
      _contextInspect.onContextReload(params);

  Future<Map<String, dynamic>> onSkillsList(Map<String, dynamic> params) =>
      _skills.onSkillsList(params);

  Future<Map<String, dynamic>> onPersonaList(Map<String, dynamic> params) =>
      _persona.onPersonaList(params);

  Future<Map<String, dynamic>> onPersonaInspect(Map<String, dynamic> params) =>
      _persona.onPersonaInspect(params);

  Future<Map<String, dynamic>> onPersonaCreate(Map<String, dynamic> params) =>
      _persona.onPersonaCreate(params);

  Future<Map<String, dynamic>> onPersonaUpdate(Map<String, dynamic> params) =>
      _persona.onPersonaUpdate(params);

  Future<Map<String, dynamic>> onPersonaDelete(Map<String, dynamic> params) =>
      _persona.onPersonaDelete(params);
}
