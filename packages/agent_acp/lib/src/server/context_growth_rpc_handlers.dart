import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';
import 'context_inspect_rpc_handlers.dart';
import 'growth_skills_rpc_handlers.dart';
import 'persona_rpc_handlers.dart';

/// Facade module for context inspection/reload, retrospective growth governance,
/// skills, and persona management RPCs ([D-1311], [D-1921]).
class ContextGrowthRpcHandlers implements AcpRpcModule {
  factory ContextGrowthRpcHandlers(AcpServerHost host) {
    final contextInspect = ContextInspectRpcHandlers(host);
    final growthSkills = GrowthSkillsRpcHandlers(
      host,
      contextInspect: contextInspect,
    );
    final persona = PersonaRpcHandlers(host);
    return ContextGrowthRpcHandlers._(
      host,
      contextInspect: contextInspect,
      growthSkills: growthSkills,
      persona: persona,
    );
  }

  const ContextGrowthRpcHandlers._(
    this.host, {
    required ContextInspectRpcHandlers contextInspect,
    required GrowthSkillsRpcHandlers growthSkills,
    required PersonaRpcHandlers persona,
  })  : _contextInspect = contextInspect,
        _growthSkills = growthSkills,
        _persona = persona;

  final AcpServerHost host;
  final ContextInspectRpcHandlers _contextInspect;
  final GrowthSkillsRpcHandlers _growthSkills;
  final PersonaRpcHandlers _persona;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.contextInspect, onContextInspect);
    router.registerRequest(AcpMethods.contextReload, onContextReload);
    router.registerRequest(AcpMethods.reflect, onReflect);
    router.registerRequest(AcpMethods.growthStatus, onGrowthStatus);
    router.registerRequest(AcpMethods.skillsList, onSkillsList);
    router.registerRequest(AcpMethods.growthTimeline, onGrowthTimeline);
    router.registerRequest(AcpMethods.growthRevert, onGrowthRevert);
    router.registerRequest(
      AcpMethods.skillPromoteShared,
      onSkillPromoteShared,
    );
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

  Future<Map<String, dynamic>> onReflect(Map<String, dynamic> params) =>
      _growthSkills.onReflect(params);

  Future<Map<String, dynamic>> onGrowthStatus(Map<String, dynamic> params) =>
      _growthSkills.onGrowthStatus(params);

  Future<Map<String, dynamic>> onSkillsList(Map<String, dynamic> params) =>
      _growthSkills.onSkillsList(params);

  Future<Map<String, dynamic>> onGrowthTimeline(Map<String, dynamic> params) =>
      _growthSkills.onGrowthTimeline(params);

  Future<Map<String, dynamic>> onGrowthRevert(Map<String, dynamic> params) =>
      _growthSkills.onGrowthRevert(params);

  Future<Map<String, dynamic>> onSkillPromoteShared(
    Map<String, dynamic> params,
  ) =>
      _growthSkills.onSkillPromoteShared(params);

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
