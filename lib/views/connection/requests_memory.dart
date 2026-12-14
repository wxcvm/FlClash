import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';

import 'requests_detail_pane.dart';

/// Local presentation choices only. A dashboard sheet can be open over the
/// page, so never write an entire stale snapshot back on close.
abstract final class RequestsMemory {
  static RequestsSegment get segment =>
      RequestsSegment.values.asNameMap()[preferences.requestsChoice('tab')] ??
      RequestsSegment.connections;

  static void pick(RequestsSegment selected) {
    if (selected != segment) _save('tab', selected.name);
  }

  static void _save(String key, String value) =>
      unawaited(preferences.saveRequestsChoice(key, value));

  static void bind<T extends Object, S extends Enum>(
    RequestsSegment tab,
    ConditionFilterController<T, S> filters, {
    RequestsSegment? entry,
  }) {
    final statusKey = '${tab.name}.status';
    final filterKey = '${tab.name}.filters';
    final connections = switch (filters) {
      final ConnectionFilterController value => value,
      _ => null,
    };
    if (entry != tab) {
      filters.status =
          filters.statuses.asNameMap()[preferences.requestsChoice(statusKey)] ??
          filters.statuses.first;
      if (connections != null) {
        connections.order =
            ConnectionOrder.values.asNameMap()[preferences.requestsChoice(
              'order',
            )] ??
            ConnectionOrder.time;
      }
      _restore(filters, preferences.requestsChoice(filterKey));
    }

    var status = filters.status;
    var order = connections?.order;
    var choices = _encode(filters);
    filters.addListener(() {
      if (filters.status != status) {
        status = filters.status;
        _save(statusKey, status.name);
      }
      if (connections != null && connections.order != order) {
        order = connections.order;
        _save('order', connections.order.name);
      }
      final next = _encode(filters);
      if (choices != next) {
        choices = next;
        _save(filterKey, next);
      }
    });
  }

  // Never serialize the search, record, arbitrary text, host, IP, app,
  // route, upstream or path. Accept only exact, fixed protocol choices on
  // both write and restore; an unknown field is not a new permission.
  static const _net = {'tcp', 'udp', 'TCP', 'UDP'};
  static const _types = {
    'A',
    'AAAA',
    'CNAME',
    'HTTPS',
    'SVCB',
    'MX',
    'NS',
    'TXT',
    'PTR',
    'SRV',
    'SOA',
    'CAA',
    'ANY',
  };
  static const _codes = {
    'NOERROR',
    'FORMERR',
    'SERVFAIL',
    'NXDOMAIN',
    'NOTIMP',
    'REFUSED',
  };
  static const _methods = {
    'GET',
    'POST',
    'HEAD',
    'PUT',
    'PATCH',
    'DELETE',
    'CONNECT',
    'OPTIONS',
    'TRACE',
  };

  static bool _allowed(Object field, String value) => switch (field) {
    ConnectionField.net || RecordFacetKind.network => _net.contains(value),
    DnsField.type || RecordFacetKind.type => _types.contains(value),
    DnsField.rcode || RecordFacetKind.rcode => _codes.contains(value),
    HttpField.method => _methods.contains(value),
    _ => false,
  };

  static String _encode<T extends Object>(
    ConditionFilterController<T, Enum> filters,
  ) => jsonEncode([
    for (final condition in filters.conditions)
      if (_allowed(condition.field, condition.value))
        [
          condition.field.name,
          condition.value,
          condition.match.name,
          condition.excludes,
        ],
    for (final filter in filters.filters)
      if (_allowed(filter.kind, filter.value)) [filter.kind.name, filter.value],
  ]);

  static void _restore<T extends Object>(
    ConditionFilterController<T, Enum> filters,
    String? raw,
  ) {
    if (raw == null || raw.length > 8192) return;
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (data is! List || data.length > 128) return;
    final fields = filters.fields.asNameMap();
    final kinds = RecordFacetKind.values.asNameMap();
    final matches = ConditionMatch.values.asNameMap();
    for (final item in data) {
      switch (item) {
        case [String name, String value, String match, bool excludes]:
          final field = fields[name];
          final operator = matches[match];
          if (field != null && operator != null && _allowed(field, value)) {
            filters.addCondition(
              RecordCondition(
                field,
                value,
                match: operator,
                excludes: excludes,
              ),
            );
          }
        case [String name, String value]:
          final kind = kinds[name];
          if (kind != null &&
              filters.facetOf(kind) != null &&
              _allowed(kind, value)) {
            filters.add(RecordFilter(kind, value));
          }
      }
    }
  }
}
