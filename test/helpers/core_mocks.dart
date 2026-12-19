import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/api/core_api.dart';

final class DecodedProxiesReset extends ProxiesReset {
  @override
  final ProxyGroupsDto groups;

  const DecodedProxiesReset(this.groups);
}
