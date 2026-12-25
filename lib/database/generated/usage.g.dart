// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../usage.dart';

// ignore_for_file: type=lint
class $UsageHoursTable extends UsageHours
    with TableInfo<$UsageHoursTable, UsageHourRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageHoursTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<int> day = GeneratedColumn<int>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hourMeta = const VerificationMeta('hour');
  @override
  late final GeneratedColumn<int> hour = GeneratedColumn<int>(
    'hour',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _directMeta = const VerificationMeta('direct');
  @override
  late final GeneratedColumn<bool> direct = GeneratedColumn<bool>(
    'direct',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("direct" IN (0, 1))',
    ),
  );
  static const VerificationMeta _upMeta = const VerificationMeta('up');
  @override
  late final GeneratedColumn<int> up = GeneratedColumn<int>(
    'up',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _downMeta = const VerificationMeta('down');
  @override
  late final GeneratedColumn<int> down = GeneratedColumn<int>(
    'down',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [day, hour, direct, up, down];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_hours';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageHourRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('hour')) {
      context.handle(
        _hourMeta,
        hour.isAcceptableOrUnknown(data['hour']!, _hourMeta),
      );
    } else if (isInserting) {
      context.missing(_hourMeta);
    }
    if (data.containsKey('direct')) {
      context.handle(
        _directMeta,
        direct.isAcceptableOrUnknown(data['direct']!, _directMeta),
      );
    } else if (isInserting) {
      context.missing(_directMeta);
    }
    if (data.containsKey('up')) {
      context.handle(_upMeta, up.isAcceptableOrUnknown(data['up']!, _upMeta));
    } else if (isInserting) {
      context.missing(_upMeta);
    }
    if (data.containsKey('down')) {
      context.handle(
        _downMeta,
        down.isAcceptableOrUnknown(data['down']!, _downMeta),
      );
    } else if (isInserting) {
      context.missing(_downMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {day, hour, direct};
  @override
  UsageHourRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageHourRow(
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}day'],
      )!,
      hour: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}hour'],
      )!,
      direct: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}direct'],
      )!,
      up: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}up'],
      )!,
      down: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}down'],
      )!,
    );
  }

  @override
  $UsageHoursTable createAlias(String alias) {
    return $UsageHoursTable(attachedDatabase, alias);
  }
}

class UsageHourRow extends DataClass implements Insertable<UsageHourRow> {
  final int day;
  final int hour;
  final bool direct;
  final int up;
  final int down;
  const UsageHourRow({
    required this.day,
    required this.hour,
    required this.direct,
    required this.up,
    required this.down,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['day'] = Variable<int>(day);
    map['hour'] = Variable<int>(hour);
    map['direct'] = Variable<bool>(direct);
    map['up'] = Variable<int>(up);
    map['down'] = Variable<int>(down);
    return map;
  }

  UsageHoursCompanion toCompanion(bool nullToAbsent) {
    return UsageHoursCompanion(
      day: Value(day),
      hour: Value(hour),
      direct: Value(direct),
      up: Value(up),
      down: Value(down),
    );
  }

  factory UsageHourRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageHourRow(
      day: serializer.fromJson<int>(json['day']),
      hour: serializer.fromJson<int>(json['hour']),
      direct: serializer.fromJson<bool>(json['direct']),
      up: serializer.fromJson<int>(json['up']),
      down: serializer.fromJson<int>(json['down']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'day': serializer.toJson<int>(day),
      'hour': serializer.toJson<int>(hour),
      'direct': serializer.toJson<bool>(direct),
      'up': serializer.toJson<int>(up),
      'down': serializer.toJson<int>(down),
    };
  }

  UsageHourRow copyWith({
    int? day,
    int? hour,
    bool? direct,
    int? up,
    int? down,
  }) => UsageHourRow(
    day: day ?? this.day,
    hour: hour ?? this.hour,
    direct: direct ?? this.direct,
    up: up ?? this.up,
    down: down ?? this.down,
  );
  UsageHourRow copyWithCompanion(UsageHoursCompanion data) {
    return UsageHourRow(
      day: data.day.present ? data.day.value : this.day,
      hour: data.hour.present ? data.hour.value : this.hour,
      direct: data.direct.present ? data.direct.value : this.direct,
      up: data.up.present ? data.up.value : this.up,
      down: data.down.present ? data.down.value : this.down,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageHourRow(')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('direct: $direct, ')
          ..write('up: $up, ')
          ..write('down: $down')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(day, hour, direct, up, down);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageHourRow &&
          other.day == this.day &&
          other.hour == this.hour &&
          other.direct == this.direct &&
          other.up == this.up &&
          other.down == this.down);
}

class UsageHoursCompanion extends UpdateCompanion<UsageHourRow> {
  final Value<int> day;
  final Value<int> hour;
  final Value<bool> direct;
  final Value<int> up;
  final Value<int> down;
  final Value<int> rowid;
  const UsageHoursCompanion({
    this.day = const Value.absent(),
    this.hour = const Value.absent(),
    this.direct = const Value.absent(),
    this.up = const Value.absent(),
    this.down = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageHoursCompanion.insert({
    required int day,
    required int hour,
    required bool direct,
    required int up,
    required int down,
    this.rowid = const Value.absent(),
  }) : day = Value(day),
       hour = Value(hour),
       direct = Value(direct),
       up = Value(up),
       down = Value(down);
  static Insertable<UsageHourRow> custom({
    Expression<int>? day,
    Expression<int>? hour,
    Expression<bool>? direct,
    Expression<int>? up,
    Expression<int>? down,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (day != null) 'day': day,
      if (hour != null) 'hour': hour,
      if (direct != null) 'direct': direct,
      if (up != null) 'up': up,
      if (down != null) 'down': down,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageHoursCompanion copyWith({
    Value<int>? day,
    Value<int>? hour,
    Value<bool>? direct,
    Value<int>? up,
    Value<int>? down,
    Value<int>? rowid,
  }) {
    return UsageHoursCompanion(
      day: day ?? this.day,
      hour: hour ?? this.hour,
      direct: direct ?? this.direct,
      up: up ?? this.up,
      down: down ?? this.down,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (day.present) {
      map['day'] = Variable<int>(day.value);
    }
    if (hour.present) {
      map['hour'] = Variable<int>(hour.value);
    }
    if (direct.present) {
      map['direct'] = Variable<bool>(direct.value);
    }
    if (up.present) {
      map['up'] = Variable<int>(up.value);
    }
    if (down.present) {
      map['down'] = Variable<int>(down.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageHoursCompanion(')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('direct: $direct, ')
          ..write('up: $up, ')
          ..write('down: $down, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageRecordsTable extends UsageRecords
    with TableInfo<$UsageRecordsTable, UsageRecordRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<int> day = GeneratedColumn<int>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _appMeta = const VerificationMeta('app');
  @override
  late final GeneratedColumn<String> app = GeneratedColumn<String>(
    'app',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _domainMeta = const VerificationMeta('domain');
  @override
  late final GeneratedColumn<String> domain = GeneratedColumn<String>(
    'domain',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostMeta = const VerificationMeta('host');
  @override
  late final GeneratedColumn<String> host = GeneratedColumn<String>(
    'host',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nodeMeta = const VerificationMeta('node');
  @override
  late final GeneratedColumn<String> node = GeneratedColumn<String>(
    'node',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _directMeta = const VerificationMeta('direct');
  @override
  late final GeneratedColumn<bool> direct = GeneratedColumn<bool>(
    'direct',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("direct" IN (0, 1))',
    ),
  );
  static const VerificationMeta _upMeta = const VerificationMeta('up');
  @override
  late final GeneratedColumn<int> up = GeneratedColumn<int>(
    'up',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _downMeta = const VerificationMeta('down');
  @override
  late final GeneratedColumn<int> down = GeneratedColumn<int>(
    'down',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    day,
    app,
    domain,
    host,
    node,
    direct,
    up,
    down,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageRecordRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('app')) {
      context.handle(
        _appMeta,
        app.isAcceptableOrUnknown(data['app']!, _appMeta),
      );
    } else if (isInserting) {
      context.missing(_appMeta);
    }
    if (data.containsKey('domain')) {
      context.handle(
        _domainMeta,
        domain.isAcceptableOrUnknown(data['domain']!, _domainMeta),
      );
    } else if (isInserting) {
      context.missing(_domainMeta);
    }
    if (data.containsKey('host')) {
      context.handle(
        _hostMeta,
        host.isAcceptableOrUnknown(data['host']!, _hostMeta),
      );
    } else if (isInserting) {
      context.missing(_hostMeta);
    }
    if (data.containsKey('node')) {
      context.handle(
        _nodeMeta,
        node.isAcceptableOrUnknown(data['node']!, _nodeMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeMeta);
    }
    if (data.containsKey('direct')) {
      context.handle(
        _directMeta,
        direct.isAcceptableOrUnknown(data['direct']!, _directMeta),
      );
    } else if (isInserting) {
      context.missing(_directMeta);
    }
    if (data.containsKey('up')) {
      context.handle(_upMeta, up.isAcceptableOrUnknown(data['up']!, _upMeta));
    } else if (isInserting) {
      context.missing(_upMeta);
    }
    if (data.containsKey('down')) {
      context.handle(
        _downMeta,
        down.isAcceptableOrUnknown(data['down']!, _downMeta),
      );
    } else if (isInserting) {
      context.missing(_downMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    day,
    app,
    domain,
    host,
    node,
    direct,
  };
  @override
  UsageRecordRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageRecordRow(
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}day'],
      )!,
      app: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}app'],
      )!,
      domain: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}domain'],
      )!,
      host: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host'],
      )!,
      node: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node'],
      )!,
      direct: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}direct'],
      )!,
      up: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}up'],
      )!,
      down: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}down'],
      )!,
    );
  }

  @override
  $UsageRecordsTable createAlias(String alias) {
    return $UsageRecordsTable(attachedDatabase, alias);
  }
}

class UsageRecordRow extends DataClass implements Insertable<UsageRecordRow> {
  final int day;
  final String app;
  final String domain;
  final String host;
  final String node;
  final bool direct;
  final int up;
  final int down;
  const UsageRecordRow({
    required this.day,
    required this.app,
    required this.domain,
    required this.host,
    required this.node,
    required this.direct,
    required this.up,
    required this.down,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['day'] = Variable<int>(day);
    map['app'] = Variable<String>(app);
    map['domain'] = Variable<String>(domain);
    map['host'] = Variable<String>(host);
    map['node'] = Variable<String>(node);
    map['direct'] = Variable<bool>(direct);
    map['up'] = Variable<int>(up);
    map['down'] = Variable<int>(down);
    return map;
  }

  UsageRecordsCompanion toCompanion(bool nullToAbsent) {
    return UsageRecordsCompanion(
      day: Value(day),
      app: Value(app),
      domain: Value(domain),
      host: Value(host),
      node: Value(node),
      direct: Value(direct),
      up: Value(up),
      down: Value(down),
    );
  }

  factory UsageRecordRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageRecordRow(
      day: serializer.fromJson<int>(json['day']),
      app: serializer.fromJson<String>(json['app']),
      domain: serializer.fromJson<String>(json['domain']),
      host: serializer.fromJson<String>(json['host']),
      node: serializer.fromJson<String>(json['node']),
      direct: serializer.fromJson<bool>(json['direct']),
      up: serializer.fromJson<int>(json['up']),
      down: serializer.fromJson<int>(json['down']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'day': serializer.toJson<int>(day),
      'app': serializer.toJson<String>(app),
      'domain': serializer.toJson<String>(domain),
      'host': serializer.toJson<String>(host),
      'node': serializer.toJson<String>(node),
      'direct': serializer.toJson<bool>(direct),
      'up': serializer.toJson<int>(up),
      'down': serializer.toJson<int>(down),
    };
  }

  UsageRecordRow copyWith({
    int? day,
    String? app,
    String? domain,
    String? host,
    String? node,
    bool? direct,
    int? up,
    int? down,
  }) => UsageRecordRow(
    day: day ?? this.day,
    app: app ?? this.app,
    domain: domain ?? this.domain,
    host: host ?? this.host,
    node: node ?? this.node,
    direct: direct ?? this.direct,
    up: up ?? this.up,
    down: down ?? this.down,
  );
  UsageRecordRow copyWithCompanion(UsageRecordsCompanion data) {
    return UsageRecordRow(
      day: data.day.present ? data.day.value : this.day,
      app: data.app.present ? data.app.value : this.app,
      domain: data.domain.present ? data.domain.value : this.domain,
      host: data.host.present ? data.host.value : this.host,
      node: data.node.present ? data.node.value : this.node,
      direct: data.direct.present ? data.direct.value : this.direct,
      up: data.up.present ? data.up.value : this.up,
      down: data.down.present ? data.down.value : this.down,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageRecordRow(')
          ..write('day: $day, ')
          ..write('app: $app, ')
          ..write('domain: $domain, ')
          ..write('host: $host, ')
          ..write('node: $node, ')
          ..write('direct: $direct, ')
          ..write('up: $up, ')
          ..write('down: $down')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(day, app, domain, host, node, direct, up, down);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageRecordRow &&
          other.day == this.day &&
          other.app == this.app &&
          other.domain == this.domain &&
          other.host == this.host &&
          other.node == this.node &&
          other.direct == this.direct &&
          other.up == this.up &&
          other.down == this.down);
}

class UsageRecordsCompanion extends UpdateCompanion<UsageRecordRow> {
  final Value<int> day;
  final Value<String> app;
  final Value<String> domain;
  final Value<String> host;
  final Value<String> node;
  final Value<bool> direct;
  final Value<int> up;
  final Value<int> down;
  final Value<int> rowid;
  const UsageRecordsCompanion({
    this.day = const Value.absent(),
    this.app = const Value.absent(),
    this.domain = const Value.absent(),
    this.host = const Value.absent(),
    this.node = const Value.absent(),
    this.direct = const Value.absent(),
    this.up = const Value.absent(),
    this.down = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageRecordsCompanion.insert({
    required int day,
    required String app,
    required String domain,
    required String host,
    required String node,
    required bool direct,
    required int up,
    required int down,
    this.rowid = const Value.absent(),
  }) : day = Value(day),
       app = Value(app),
       domain = Value(domain),
       host = Value(host),
       node = Value(node),
       direct = Value(direct),
       up = Value(up),
       down = Value(down);
  static Insertable<UsageRecordRow> custom({
    Expression<int>? day,
    Expression<String>? app,
    Expression<String>? domain,
    Expression<String>? host,
    Expression<String>? node,
    Expression<bool>? direct,
    Expression<int>? up,
    Expression<int>? down,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (day != null) 'day': day,
      if (app != null) 'app': app,
      if (domain != null) 'domain': domain,
      if (host != null) 'host': host,
      if (node != null) 'node': node,
      if (direct != null) 'direct': direct,
      if (up != null) 'up': up,
      if (down != null) 'down': down,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageRecordsCompanion copyWith({
    Value<int>? day,
    Value<String>? app,
    Value<String>? domain,
    Value<String>? host,
    Value<String>? node,
    Value<bool>? direct,
    Value<int>? up,
    Value<int>? down,
    Value<int>? rowid,
  }) {
    return UsageRecordsCompanion(
      day: day ?? this.day,
      app: app ?? this.app,
      domain: domain ?? this.domain,
      host: host ?? this.host,
      node: node ?? this.node,
      direct: direct ?? this.direct,
      up: up ?? this.up,
      down: down ?? this.down,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (day.present) {
      map['day'] = Variable<int>(day.value);
    }
    if (app.present) {
      map['app'] = Variable<String>(app.value);
    }
    if (domain.present) {
      map['domain'] = Variable<String>(domain.value);
    }
    if (host.present) {
      map['host'] = Variable<String>(host.value);
    }
    if (node.present) {
      map['node'] = Variable<String>(node.value);
    }
    if (direct.present) {
      map['direct'] = Variable<bool>(direct.value);
    }
    if (up.present) {
      map['up'] = Variable<int>(up.value);
    }
    if (down.present) {
      map['down'] = Variable<int>(down.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageRecordsCompanion(')
          ..write('day: $day, ')
          ..write('app: $app, ')
          ..write('domain: $domain, ')
          ..write('host: $host, ')
          ..write('node: $node, ')
          ..write('direct: $direct, ')
          ..write('up: $up, ')
          ..write('down: $down, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageMarksTable extends UsageMarks
    with TableInfo<$UsageMarksTable, UsageMarkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageMarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<int> value = GeneratedColumn<int>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [name, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_marks';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageMarkRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  UsageMarkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageMarkRow(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $UsageMarksTable createAlias(String alias) {
    return $UsageMarksTable(attachedDatabase, alias);
  }
}

class UsageMarkRow extends DataClass implements Insertable<UsageMarkRow> {
  final String name;
  final int value;
  const UsageMarkRow({required this.name, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    map['value'] = Variable<int>(value);
    return map;
  }

  UsageMarksCompanion toCompanion(bool nullToAbsent) {
    return UsageMarksCompanion(name: Value(name), value: Value(value));
  }

  factory UsageMarkRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageMarkRow(
      name: serializer.fromJson<String>(json['name']),
      value: serializer.fromJson<int>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'name': serializer.toJson<String>(name),
      'value': serializer.toJson<int>(value),
    };
  }

  UsageMarkRow copyWith({String? name, int? value}) =>
      UsageMarkRow(name: name ?? this.name, value: value ?? this.value);
  UsageMarkRow copyWithCompanion(UsageMarksCompanion data) {
    return UsageMarkRow(
      name: data.name.present ? data.name.value : this.name,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageMarkRow(')
          ..write('name: $name, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(name, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageMarkRow &&
          other.name == this.name &&
          other.value == this.value);
}

class UsageMarksCompanion extends UpdateCompanion<UsageMarkRow> {
  final Value<String> name;
  final Value<int> value;
  final Value<int> rowid;
  const UsageMarksCompanion({
    this.name = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageMarksCompanion.insert({
    required String name,
    required int value,
    this.rowid = const Value.absent(),
  }) : name = Value(name),
       value = Value(value);
  static Insertable<UsageMarkRow> custom({
    Expression<String>? name,
    Expression<int>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageMarksCompanion copyWith({
    Value<String>? name,
    Value<int>? value,
    Value<int>? rowid,
  }) {
    return UsageMarksCompanion(
      name: name ?? this.name,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (value.present) {
      map['value'] = Variable<int>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageMarksCompanion(')
          ..write('name: $name, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageUnclassifiedReceiptsTable extends UsageUnclassifiedReceipts
    with
        TableInfo<
          $UsageUnclassifiedReceiptsTable,
          UsageUnclassifiedReceiptRow
        > {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageUnclassifiedReceiptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _engineMeta = const VerificationMeta('engine');
  @override
  late final GeneratedColumn<String> engine = GeneratedColumn<String>(
    'engine',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _epochMeta = const VerificationMeta('epoch');
  @override
  late final GeneratedColumn<String> epoch = GeneratedColumn<String>(
    'epoch',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sequenceMeta = const VerificationMeta(
    'sequence',
  );
  @override
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
    'sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<int> day = GeneratedColumn<int>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hourMeta = const VerificationMeta('hour');
  @override
  late final GeneratedColumn<int> hour = GeneratedColumn<int>(
    'hour',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _upMeta = const VerificationMeta('up');
  @override
  late final GeneratedColumn<int> up = GeneratedColumn<int>(
    'up',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _downMeta = const VerificationMeta('down');
  @override
  late final GeneratedColumn<int> down = GeneratedColumn<int>(
    'down',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    engine,
    epoch,
    sequence,
    day,
    hour,
    up,
    down,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_unclassified_receipts';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageUnclassifiedReceiptRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('engine')) {
      context.handle(
        _engineMeta,
        engine.isAcceptableOrUnknown(data['engine']!, _engineMeta),
      );
    } else if (isInserting) {
      context.missing(_engineMeta);
    }
    if (data.containsKey('epoch')) {
      context.handle(
        _epochMeta,
        epoch.isAcceptableOrUnknown(data['epoch']!, _epochMeta),
      );
    } else if (isInserting) {
      context.missing(_epochMeta);
    }
    if (data.containsKey('sequence')) {
      context.handle(
        _sequenceMeta,
        sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta),
      );
    } else if (isInserting) {
      context.missing(_sequenceMeta);
    }
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('hour')) {
      context.handle(
        _hourMeta,
        hour.isAcceptableOrUnknown(data['hour']!, _hourMeta),
      );
    } else if (isInserting) {
      context.missing(_hourMeta);
    }
    if (data.containsKey('up')) {
      context.handle(_upMeta, up.isAcceptableOrUnknown(data['up']!, _upMeta));
    } else if (isInserting) {
      context.missing(_upMeta);
    }
    if (data.containsKey('down')) {
      context.handle(
        _downMeta,
        down.isAcceptableOrUnknown(data['down']!, _downMeta),
      );
    } else if (isInserting) {
      context.missing(_downMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {engine, epoch, sequence};
  @override
  UsageUnclassifiedReceiptRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageUnclassifiedReceiptRow(
      engine: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}engine'],
      )!,
      epoch: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}epoch'],
      )!,
      sequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sequence'],
      )!,
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}day'],
      )!,
      hour: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}hour'],
      )!,
      up: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}up'],
      )!,
      down: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}down'],
      )!,
    );
  }

  @override
  $UsageUnclassifiedReceiptsTable createAlias(String alias) {
    return $UsageUnclassifiedReceiptsTable(attachedDatabase, alias);
  }
}

class UsageUnclassifiedReceiptRow extends DataClass
    implements Insertable<UsageUnclassifiedReceiptRow> {
  final String engine;
  final String epoch;
  final int sequence;
  final int day;
  final int hour;
  final int up;
  final int down;
  const UsageUnclassifiedReceiptRow({
    required this.engine,
    required this.epoch,
    required this.sequence,
    required this.day,
    required this.hour,
    required this.up,
    required this.down,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['engine'] = Variable<String>(engine);
    map['epoch'] = Variable<String>(epoch);
    map['sequence'] = Variable<int>(sequence);
    map['day'] = Variable<int>(day);
    map['hour'] = Variable<int>(hour);
    map['up'] = Variable<int>(up);
    map['down'] = Variable<int>(down);
    return map;
  }

  UsageUnclassifiedReceiptsCompanion toCompanion(bool nullToAbsent) {
    return UsageUnclassifiedReceiptsCompanion(
      engine: Value(engine),
      epoch: Value(epoch),
      sequence: Value(sequence),
      day: Value(day),
      hour: Value(hour),
      up: Value(up),
      down: Value(down),
    );
  }

  factory UsageUnclassifiedReceiptRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageUnclassifiedReceiptRow(
      engine: serializer.fromJson<String>(json['engine']),
      epoch: serializer.fromJson<String>(json['epoch']),
      sequence: serializer.fromJson<int>(json['sequence']),
      day: serializer.fromJson<int>(json['day']),
      hour: serializer.fromJson<int>(json['hour']),
      up: serializer.fromJson<int>(json['up']),
      down: serializer.fromJson<int>(json['down']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'engine': serializer.toJson<String>(engine),
      'epoch': serializer.toJson<String>(epoch),
      'sequence': serializer.toJson<int>(sequence),
      'day': serializer.toJson<int>(day),
      'hour': serializer.toJson<int>(hour),
      'up': serializer.toJson<int>(up),
      'down': serializer.toJson<int>(down),
    };
  }

  UsageUnclassifiedReceiptRow copyWith({
    String? engine,
    String? epoch,
    int? sequence,
    int? day,
    int? hour,
    int? up,
    int? down,
  }) => UsageUnclassifiedReceiptRow(
    engine: engine ?? this.engine,
    epoch: epoch ?? this.epoch,
    sequence: sequence ?? this.sequence,
    day: day ?? this.day,
    hour: hour ?? this.hour,
    up: up ?? this.up,
    down: down ?? this.down,
  );
  UsageUnclassifiedReceiptRow copyWithCompanion(
    UsageUnclassifiedReceiptsCompanion data,
  ) {
    return UsageUnclassifiedReceiptRow(
      engine: data.engine.present ? data.engine.value : this.engine,
      epoch: data.epoch.present ? data.epoch.value : this.epoch,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      day: data.day.present ? data.day.value : this.day,
      hour: data.hour.present ? data.hour.value : this.hour,
      up: data.up.present ? data.up.value : this.up,
      down: data.down.present ? data.down.value : this.down,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedReceiptRow(')
          ..write('engine: $engine, ')
          ..write('epoch: $epoch, ')
          ..write('sequence: $sequence, ')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('up: $up, ')
          ..write('down: $down')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(engine, epoch, sequence, day, hour, up, down);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageUnclassifiedReceiptRow &&
          other.engine == this.engine &&
          other.epoch == this.epoch &&
          other.sequence == this.sequence &&
          other.day == this.day &&
          other.hour == this.hour &&
          other.up == this.up &&
          other.down == this.down);
}

class UsageUnclassifiedReceiptsCompanion
    extends UpdateCompanion<UsageUnclassifiedReceiptRow> {
  final Value<String> engine;
  final Value<String> epoch;
  final Value<int> sequence;
  final Value<int> day;
  final Value<int> hour;
  final Value<int> up;
  final Value<int> down;
  final Value<int> rowid;
  const UsageUnclassifiedReceiptsCompanion({
    this.engine = const Value.absent(),
    this.epoch = const Value.absent(),
    this.sequence = const Value.absent(),
    this.day = const Value.absent(),
    this.hour = const Value.absent(),
    this.up = const Value.absent(),
    this.down = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageUnclassifiedReceiptsCompanion.insert({
    required String engine,
    required String epoch,
    required int sequence,
    required int day,
    required int hour,
    required int up,
    required int down,
    this.rowid = const Value.absent(),
  }) : engine = Value(engine),
       epoch = Value(epoch),
       sequence = Value(sequence),
       day = Value(day),
       hour = Value(hour),
       up = Value(up),
       down = Value(down);
  static Insertable<UsageUnclassifiedReceiptRow> custom({
    Expression<String>? engine,
    Expression<String>? epoch,
    Expression<int>? sequence,
    Expression<int>? day,
    Expression<int>? hour,
    Expression<int>? up,
    Expression<int>? down,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (engine != null) 'engine': engine,
      if (epoch != null) 'epoch': epoch,
      if (sequence != null) 'sequence': sequence,
      if (day != null) 'day': day,
      if (hour != null) 'hour': hour,
      if (up != null) 'up': up,
      if (down != null) 'down': down,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageUnclassifiedReceiptsCompanion copyWith({
    Value<String>? engine,
    Value<String>? epoch,
    Value<int>? sequence,
    Value<int>? day,
    Value<int>? hour,
    Value<int>? up,
    Value<int>? down,
    Value<int>? rowid,
  }) {
    return UsageUnclassifiedReceiptsCompanion(
      engine: engine ?? this.engine,
      epoch: epoch ?? this.epoch,
      sequence: sequence ?? this.sequence,
      day: day ?? this.day,
      hour: hour ?? this.hour,
      up: up ?? this.up,
      down: down ?? this.down,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (engine.present) {
      map['engine'] = Variable<String>(engine.value);
    }
    if (epoch.present) {
      map['epoch'] = Variable<String>(epoch.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (day.present) {
      map['day'] = Variable<int>(day.value);
    }
    if (hour.present) {
      map['hour'] = Variable<int>(hour.value);
    }
    if (up.present) {
      map['up'] = Variable<int>(up.value);
    }
    if (down.present) {
      map['down'] = Variable<int>(down.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedReceiptsCompanion(')
          ..write('engine: $engine, ')
          ..write('epoch: $epoch, ')
          ..write('sequence: $sequence, ')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('up: $up, ')
          ..write('down: $down, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageUnclassifiedEpochsTable extends UsageUnclassifiedEpochs
    with TableInfo<$UsageUnclassifiedEpochsTable, UsageUnclassifiedEpochRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageUnclassifiedEpochsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _engineMeta = const VerificationMeta('engine');
  @override
  late final GeneratedColumn<String> engine = GeneratedColumn<String>(
    'engine',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _epochMeta = const VerificationMeta('epoch');
  @override
  late final GeneratedColumn<String> epoch = GeneratedColumn<String>(
    'epoch',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _retiredMeta = const VerificationMeta(
    'retired',
  );
  @override
  late final GeneratedColumn<bool> retired = GeneratedColumn<bool>(
    'retired',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("retired" IN (0, 1))',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [engine, epoch, retired];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_unclassified_epochs';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageUnclassifiedEpochRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('engine')) {
      context.handle(
        _engineMeta,
        engine.isAcceptableOrUnknown(data['engine']!, _engineMeta),
      );
    } else if (isInserting) {
      context.missing(_engineMeta);
    }
    if (data.containsKey('epoch')) {
      context.handle(
        _epochMeta,
        epoch.isAcceptableOrUnknown(data['epoch']!, _epochMeta),
      );
    } else if (isInserting) {
      context.missing(_epochMeta);
    }
    if (data.containsKey('retired')) {
      context.handle(
        _retiredMeta,
        retired.isAcceptableOrUnknown(data['retired']!, _retiredMeta),
      );
    } else if (isInserting) {
      context.missing(_retiredMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {engine, epoch};
  @override
  UsageUnclassifiedEpochRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageUnclassifiedEpochRow(
      engine: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}engine'],
      )!,
      epoch: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}epoch'],
      )!,
      retired: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}retired'],
      )!,
    );
  }

  @override
  $UsageUnclassifiedEpochsTable createAlias(String alias) {
    return $UsageUnclassifiedEpochsTable(attachedDatabase, alias);
  }
}

class UsageUnclassifiedEpochRow extends DataClass
    implements Insertable<UsageUnclassifiedEpochRow> {
  final String engine;
  final String epoch;
  final bool retired;
  const UsageUnclassifiedEpochRow({
    required this.engine,
    required this.epoch,
    required this.retired,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['engine'] = Variable<String>(engine);
    map['epoch'] = Variable<String>(epoch);
    map['retired'] = Variable<bool>(retired);
    return map;
  }

  UsageUnclassifiedEpochsCompanion toCompanion(bool nullToAbsent) {
    return UsageUnclassifiedEpochsCompanion(
      engine: Value(engine),
      epoch: Value(epoch),
      retired: Value(retired),
    );
  }

  factory UsageUnclassifiedEpochRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageUnclassifiedEpochRow(
      engine: serializer.fromJson<String>(json['engine']),
      epoch: serializer.fromJson<String>(json['epoch']),
      retired: serializer.fromJson<bool>(json['retired']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'engine': serializer.toJson<String>(engine),
      'epoch': serializer.toJson<String>(epoch),
      'retired': serializer.toJson<bool>(retired),
    };
  }

  UsageUnclassifiedEpochRow copyWith({
    String? engine,
    String? epoch,
    bool? retired,
  }) => UsageUnclassifiedEpochRow(
    engine: engine ?? this.engine,
    epoch: epoch ?? this.epoch,
    retired: retired ?? this.retired,
  );
  UsageUnclassifiedEpochRow copyWithCompanion(
    UsageUnclassifiedEpochsCompanion data,
  ) {
    return UsageUnclassifiedEpochRow(
      engine: data.engine.present ? data.engine.value : this.engine,
      epoch: data.epoch.present ? data.epoch.value : this.epoch,
      retired: data.retired.present ? data.retired.value : this.retired,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedEpochRow(')
          ..write('engine: $engine, ')
          ..write('epoch: $epoch, ')
          ..write('retired: $retired')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(engine, epoch, retired);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageUnclassifiedEpochRow &&
          other.engine == this.engine &&
          other.epoch == this.epoch &&
          other.retired == this.retired);
}

class UsageUnclassifiedEpochsCompanion
    extends UpdateCompanion<UsageUnclassifiedEpochRow> {
  final Value<String> engine;
  final Value<String> epoch;
  final Value<bool> retired;
  final Value<int> rowid;
  const UsageUnclassifiedEpochsCompanion({
    this.engine = const Value.absent(),
    this.epoch = const Value.absent(),
    this.retired = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageUnclassifiedEpochsCompanion.insert({
    required String engine,
    required String epoch,
    required bool retired,
    this.rowid = const Value.absent(),
  }) : engine = Value(engine),
       epoch = Value(epoch),
       retired = Value(retired);
  static Insertable<UsageUnclassifiedEpochRow> custom({
    Expression<String>? engine,
    Expression<String>? epoch,
    Expression<bool>? retired,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (engine != null) 'engine': engine,
      if (epoch != null) 'epoch': epoch,
      if (retired != null) 'retired': retired,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageUnclassifiedEpochsCompanion copyWith({
    Value<String>? engine,
    Value<String>? epoch,
    Value<bool>? retired,
    Value<int>? rowid,
  }) {
    return UsageUnclassifiedEpochsCompanion(
      engine: engine ?? this.engine,
      epoch: epoch ?? this.epoch,
      retired: retired ?? this.retired,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (engine.present) {
      map['engine'] = Variable<String>(engine.value);
    }
    if (epoch.present) {
      map['epoch'] = Variable<String>(epoch.value);
    }
    if (retired.present) {
      map['retired'] = Variable<bool>(retired.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedEpochsCompanion(')
          ..write('engine: $engine, ')
          ..write('epoch: $epoch, ')
          ..write('retired: $retired, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageUnclassifiedHoursTable extends UsageUnclassifiedHours
    with TableInfo<$UsageUnclassifiedHoursTable, UsageUnclassifiedHourRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageUnclassifiedHoursTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _engineMeta = const VerificationMeta('engine');
  @override
  late final GeneratedColumn<String> engine = GeneratedColumn<String>(
    'engine',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<int> day = GeneratedColumn<int>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hourMeta = const VerificationMeta('hour');
  @override
  late final GeneratedColumn<int> hour = GeneratedColumn<int>(
    'hour',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _upMeta = const VerificationMeta('up');
  @override
  late final GeneratedColumn<int> up = GeneratedColumn<int>(
    'up',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _downMeta = const VerificationMeta('down');
  @override
  late final GeneratedColumn<int> down = GeneratedColumn<int>(
    'down',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [engine, day, hour, up, down];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_unclassified_hours';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageUnclassifiedHourRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('engine')) {
      context.handle(
        _engineMeta,
        engine.isAcceptableOrUnknown(data['engine']!, _engineMeta),
      );
    } else if (isInserting) {
      context.missing(_engineMeta);
    }
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('hour')) {
      context.handle(
        _hourMeta,
        hour.isAcceptableOrUnknown(data['hour']!, _hourMeta),
      );
    } else if (isInserting) {
      context.missing(_hourMeta);
    }
    if (data.containsKey('up')) {
      context.handle(_upMeta, up.isAcceptableOrUnknown(data['up']!, _upMeta));
    } else if (isInserting) {
      context.missing(_upMeta);
    }
    if (data.containsKey('down')) {
      context.handle(
        _downMeta,
        down.isAcceptableOrUnknown(data['down']!, _downMeta),
      );
    } else if (isInserting) {
      context.missing(_downMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {engine, day, hour};
  @override
  UsageUnclassifiedHourRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageUnclassifiedHourRow(
      engine: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}engine'],
      )!,
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}day'],
      )!,
      hour: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}hour'],
      )!,
      up: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}up'],
      )!,
      down: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}down'],
      )!,
    );
  }

  @override
  $UsageUnclassifiedHoursTable createAlias(String alias) {
    return $UsageUnclassifiedHoursTable(attachedDatabase, alias);
  }
}

class UsageUnclassifiedHourRow extends DataClass
    implements Insertable<UsageUnclassifiedHourRow> {
  final String engine;
  final int day;
  final int hour;
  final int up;
  final int down;
  const UsageUnclassifiedHourRow({
    required this.engine,
    required this.day,
    required this.hour,
    required this.up,
    required this.down,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['engine'] = Variable<String>(engine);
    map['day'] = Variable<int>(day);
    map['hour'] = Variable<int>(hour);
    map['up'] = Variable<int>(up);
    map['down'] = Variable<int>(down);
    return map;
  }

  UsageUnclassifiedHoursCompanion toCompanion(bool nullToAbsent) {
    return UsageUnclassifiedHoursCompanion(
      engine: Value(engine),
      day: Value(day),
      hour: Value(hour),
      up: Value(up),
      down: Value(down),
    );
  }

  factory UsageUnclassifiedHourRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageUnclassifiedHourRow(
      engine: serializer.fromJson<String>(json['engine']),
      day: serializer.fromJson<int>(json['day']),
      hour: serializer.fromJson<int>(json['hour']),
      up: serializer.fromJson<int>(json['up']),
      down: serializer.fromJson<int>(json['down']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'engine': serializer.toJson<String>(engine),
      'day': serializer.toJson<int>(day),
      'hour': serializer.toJson<int>(hour),
      'up': serializer.toJson<int>(up),
      'down': serializer.toJson<int>(down),
    };
  }

  UsageUnclassifiedHourRow copyWith({
    String? engine,
    int? day,
    int? hour,
    int? up,
    int? down,
  }) => UsageUnclassifiedHourRow(
    engine: engine ?? this.engine,
    day: day ?? this.day,
    hour: hour ?? this.hour,
    up: up ?? this.up,
    down: down ?? this.down,
  );
  UsageUnclassifiedHourRow copyWithCompanion(
    UsageUnclassifiedHoursCompanion data,
  ) {
    return UsageUnclassifiedHourRow(
      engine: data.engine.present ? data.engine.value : this.engine,
      day: data.day.present ? data.day.value : this.day,
      hour: data.hour.present ? data.hour.value : this.hour,
      up: data.up.present ? data.up.value : this.up,
      down: data.down.present ? data.down.value : this.down,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedHourRow(')
          ..write('engine: $engine, ')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('up: $up, ')
          ..write('down: $down')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(engine, day, hour, up, down);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageUnclassifiedHourRow &&
          other.engine == this.engine &&
          other.day == this.day &&
          other.hour == this.hour &&
          other.up == this.up &&
          other.down == this.down);
}

class UsageUnclassifiedHoursCompanion
    extends UpdateCompanion<UsageUnclassifiedHourRow> {
  final Value<String> engine;
  final Value<int> day;
  final Value<int> hour;
  final Value<int> up;
  final Value<int> down;
  final Value<int> rowid;
  const UsageUnclassifiedHoursCompanion({
    this.engine = const Value.absent(),
    this.day = const Value.absent(),
    this.hour = const Value.absent(),
    this.up = const Value.absent(),
    this.down = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageUnclassifiedHoursCompanion.insert({
    required String engine,
    required int day,
    required int hour,
    required int up,
    required int down,
    this.rowid = const Value.absent(),
  }) : engine = Value(engine),
       day = Value(day),
       hour = Value(hour),
       up = Value(up),
       down = Value(down);
  static Insertable<UsageUnclassifiedHourRow> custom({
    Expression<String>? engine,
    Expression<int>? day,
    Expression<int>? hour,
    Expression<int>? up,
    Expression<int>? down,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (engine != null) 'engine': engine,
      if (day != null) 'day': day,
      if (hour != null) 'hour': hour,
      if (up != null) 'up': up,
      if (down != null) 'down': down,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageUnclassifiedHoursCompanion copyWith({
    Value<String>? engine,
    Value<int>? day,
    Value<int>? hour,
    Value<int>? up,
    Value<int>? down,
    Value<int>? rowid,
  }) {
    return UsageUnclassifiedHoursCompanion(
      engine: engine ?? this.engine,
      day: day ?? this.day,
      hour: hour ?? this.hour,
      up: up ?? this.up,
      down: down ?? this.down,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (engine.present) {
      map['engine'] = Variable<String>(engine.value);
    }
    if (day.present) {
      map['day'] = Variable<int>(day.value);
    }
    if (hour.present) {
      map['hour'] = Variable<int>(hour.value);
    }
    if (up.present) {
      map['up'] = Variable<int>(up.value);
    }
    if (down.present) {
      map['down'] = Variable<int>(down.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageUnclassifiedHoursCompanion(')
          ..write('engine: $engine, ')
          ..write('day: $day, ')
          ..write('hour: $hour, ')
          ..write('up: $up, ')
          ..write('down: $down, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$UsageDatabase extends GeneratedDatabase {
  _$UsageDatabase(QueryExecutor e) : super(e);
  $UsageDatabaseManager get managers => $UsageDatabaseManager(this);
  late final $UsageHoursTable usageHours = $UsageHoursTable(this);
  late final $UsageRecordsTable usageRecords = $UsageRecordsTable(this);
  late final $UsageMarksTable usageMarks = $UsageMarksTable(this);
  late final $UsageUnclassifiedReceiptsTable usageUnclassifiedReceipts =
      $UsageUnclassifiedReceiptsTable(this);
  late final $UsageUnclassifiedEpochsTable usageUnclassifiedEpochs =
      $UsageUnclassifiedEpochsTable(this);
  late final $UsageUnclassifiedHoursTable usageUnclassifiedHours =
      $UsageUnclassifiedHoursTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    usageHours,
    usageRecords,
    usageMarks,
    usageUnclassifiedReceipts,
    usageUnclassifiedEpochs,
    usageUnclassifiedHours,
  ];
}

typedef $$UsageHoursTableCreateCompanionBuilder =
    UsageHoursCompanion Function({
      required int day,
      required int hour,
      required bool direct,
      required int up,
      required int down,
      Value<int> rowid,
    });
typedef $$UsageHoursTableUpdateCompanionBuilder =
    UsageHoursCompanion Function({
      Value<int> day,
      Value<int> hour,
      Value<bool> direct,
      Value<int> up,
      Value<int> down,
      Value<int> rowid,
    });

class $$UsageHoursTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageHoursTable> {
  $$UsageHoursTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get direct => $composableBuilder(
    column: $table.direct,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageHoursTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageHoursTable> {
  $$UsageHoursTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get direct => $composableBuilder(
    column: $table.direct,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageHoursTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageHoursTable> {
  $$UsageHoursTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<int> get hour =>
      $composableBuilder(column: $table.hour, builder: (column) => column);

  GeneratedColumn<bool> get direct =>
      $composableBuilder(column: $table.direct, builder: (column) => column);

  GeneratedColumn<int> get up =>
      $composableBuilder(column: $table.up, builder: (column) => column);

  GeneratedColumn<int> get down =>
      $composableBuilder(column: $table.down, builder: (column) => column);
}

class $$UsageHoursTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageHoursTable,
          UsageHourRow,
          $$UsageHoursTableFilterComposer,
          $$UsageHoursTableOrderingComposer,
          $$UsageHoursTableAnnotationComposer,
          $$UsageHoursTableCreateCompanionBuilder,
          $$UsageHoursTableUpdateCompanionBuilder,
          (
            UsageHourRow,
            BaseReferences<_$UsageDatabase, $UsageHoursTable, UsageHourRow>,
          ),
          UsageHourRow,
          PrefetchHooks Function()
        > {
  $$UsageHoursTableTableManager(_$UsageDatabase db, $UsageHoursTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageHoursTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsageHoursTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsageHoursTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> day = const Value.absent(),
                Value<int> hour = const Value.absent(),
                Value<bool> direct = const Value.absent(),
                Value<int> up = const Value.absent(),
                Value<int> down = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageHoursCompanion(
                day: day,
                hour: hour,
                direct: direct,
                up: up,
                down: down,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int day,
                required int hour,
                required bool direct,
                required int up,
                required int down,
                Value<int> rowid = const Value.absent(),
              }) => UsageHoursCompanion.insert(
                day: day,
                hour: hour,
                direct: direct,
                up: up,
                down: down,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$UsageHoursTable, UsageHourRow>(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageHoursTable,
                    UsageHourRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageHoursTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageHoursTable,
      UsageHourRow,
      $$UsageHoursTableFilterComposer,
      $$UsageHoursTableOrderingComposer,
      $$UsageHoursTableAnnotationComposer,
      $$UsageHoursTableCreateCompanionBuilder,
      $$UsageHoursTableUpdateCompanionBuilder,
      (
        UsageHourRow,
        BaseReferences<_$UsageDatabase, $UsageHoursTable, UsageHourRow>,
      ),
      UsageHourRow,
      PrefetchHooks Function()
    >;
typedef $$UsageRecordsTableCreateCompanionBuilder =
    UsageRecordsCompanion Function({
      required int day,
      required String app,
      required String domain,
      required String host,
      required String node,
      required bool direct,
      required int up,
      required int down,
      Value<int> rowid,
    });
typedef $$UsageRecordsTableUpdateCompanionBuilder =
    UsageRecordsCompanion Function({
      Value<int> day,
      Value<String> app,
      Value<String> domain,
      Value<String> host,
      Value<String> node,
      Value<bool> direct,
      Value<int> up,
      Value<int> down,
      Value<int> rowid,
    });

class $$UsageRecordsTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageRecordsTable> {
  $$UsageRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get app => $composableBuilder(
    column: $table.app,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get domain => $composableBuilder(
    column: $table.domain,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get node => $composableBuilder(
    column: $table.node,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get direct => $composableBuilder(
    column: $table.direct,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageRecordsTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageRecordsTable> {
  $$UsageRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get app => $composableBuilder(
    column: $table.app,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get domain => $composableBuilder(
    column: $table.domain,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get node => $composableBuilder(
    column: $table.node,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get direct => $composableBuilder(
    column: $table.direct,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageRecordsTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageRecordsTable> {
  $$UsageRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<String> get app =>
      $composableBuilder(column: $table.app, builder: (column) => column);

  GeneratedColumn<String> get domain =>
      $composableBuilder(column: $table.domain, builder: (column) => column);

  GeneratedColumn<String> get host =>
      $composableBuilder(column: $table.host, builder: (column) => column);

  GeneratedColumn<String> get node =>
      $composableBuilder(column: $table.node, builder: (column) => column);

  GeneratedColumn<bool> get direct =>
      $composableBuilder(column: $table.direct, builder: (column) => column);

  GeneratedColumn<int> get up =>
      $composableBuilder(column: $table.up, builder: (column) => column);

  GeneratedColumn<int> get down =>
      $composableBuilder(column: $table.down, builder: (column) => column);
}

class $$UsageRecordsTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageRecordsTable,
          UsageRecordRow,
          $$UsageRecordsTableFilterComposer,
          $$UsageRecordsTableOrderingComposer,
          $$UsageRecordsTableAnnotationComposer,
          $$UsageRecordsTableCreateCompanionBuilder,
          $$UsageRecordsTableUpdateCompanionBuilder,
          (
            UsageRecordRow,
            BaseReferences<_$UsageDatabase, $UsageRecordsTable, UsageRecordRow>,
          ),
          UsageRecordRow,
          PrefetchHooks Function()
        > {
  $$UsageRecordsTableTableManager(_$UsageDatabase db, $UsageRecordsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageRecordsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsageRecordsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsageRecordsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> day = const Value.absent(),
                Value<String> app = const Value.absent(),
                Value<String> domain = const Value.absent(),
                Value<String> host = const Value.absent(),
                Value<String> node = const Value.absent(),
                Value<bool> direct = const Value.absent(),
                Value<int> up = const Value.absent(),
                Value<int> down = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageRecordsCompanion(
                day: day,
                app: app,
                domain: domain,
                host: host,
                node: node,
                direct: direct,
                up: up,
                down: down,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int day,
                required String app,
                required String domain,
                required String host,
                required String node,
                required bool direct,
                required int up,
                required int down,
                Value<int> rowid = const Value.absent(),
              }) => UsageRecordsCompanion.insert(
                day: day,
                app: app,
                domain: domain,
                host: host,
                node: node,
                direct: direct,
                up: up,
                down: down,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$UsageRecordsTable, UsageRecordRow>(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageRecordsTable,
                    UsageRecordRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageRecordsTable,
      UsageRecordRow,
      $$UsageRecordsTableFilterComposer,
      $$UsageRecordsTableOrderingComposer,
      $$UsageRecordsTableAnnotationComposer,
      $$UsageRecordsTableCreateCompanionBuilder,
      $$UsageRecordsTableUpdateCompanionBuilder,
      (
        UsageRecordRow,
        BaseReferences<_$UsageDatabase, $UsageRecordsTable, UsageRecordRow>,
      ),
      UsageRecordRow,
      PrefetchHooks Function()
    >;
typedef $$UsageMarksTableCreateCompanionBuilder =
    UsageMarksCompanion Function({
      required String name,
      required int value,
      Value<int> rowid,
    });
typedef $$UsageMarksTableUpdateCompanionBuilder =
    UsageMarksCompanion Function({
      Value<String> name,
      Value<int> value,
      Value<int> rowid,
    });

class $$UsageMarksTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageMarksTable> {
  $$UsageMarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageMarksTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageMarksTable> {
  $$UsageMarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageMarksTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageMarksTable> {
  $$UsageMarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$UsageMarksTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageMarksTable,
          UsageMarkRow,
          $$UsageMarksTableFilterComposer,
          $$UsageMarksTableOrderingComposer,
          $$UsageMarksTableAnnotationComposer,
          $$UsageMarksTableCreateCompanionBuilder,
          $$UsageMarksTableUpdateCompanionBuilder,
          (
            UsageMarkRow,
            BaseReferences<_$UsageDatabase, $UsageMarksTable, UsageMarkRow>,
          ),
          UsageMarkRow,
          PrefetchHooks Function()
        > {
  $$UsageMarksTableTableManager(_$UsageDatabase db, $UsageMarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageMarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsageMarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsageMarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> name = const Value.absent(),
                Value<int> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageMarksCompanion(name: name, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String name,
                required int value,
                Value<int> rowid = const Value.absent(),
              }) => UsageMarksCompanion.insert(
                name: name,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$UsageMarksTable, UsageMarkRow>(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageMarksTable,
                    UsageMarkRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageMarksTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageMarksTable,
      UsageMarkRow,
      $$UsageMarksTableFilterComposer,
      $$UsageMarksTableOrderingComposer,
      $$UsageMarksTableAnnotationComposer,
      $$UsageMarksTableCreateCompanionBuilder,
      $$UsageMarksTableUpdateCompanionBuilder,
      (
        UsageMarkRow,
        BaseReferences<_$UsageDatabase, $UsageMarksTable, UsageMarkRow>,
      ),
      UsageMarkRow,
      PrefetchHooks Function()
    >;
typedef $$UsageUnclassifiedReceiptsTableCreateCompanionBuilder =
    UsageUnclassifiedReceiptsCompanion Function({
      required String engine,
      required String epoch,
      required int sequence,
      required int day,
      required int hour,
      required int up,
      required int down,
      Value<int> rowid,
    });
typedef $$UsageUnclassifiedReceiptsTableUpdateCompanionBuilder =
    UsageUnclassifiedReceiptsCompanion Function({
      Value<String> engine,
      Value<String> epoch,
      Value<int> sequence,
      Value<int> day,
      Value<int> hour,
      Value<int> up,
      Value<int> down,
      Value<int> rowid,
    });

class $$UsageUnclassifiedReceiptsTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedReceiptsTable> {
  $$UsageUnclassifiedReceiptsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get epoch => $composableBuilder(
    column: $table.epoch,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageUnclassifiedReceiptsTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedReceiptsTable> {
  $$UsageUnclassifiedReceiptsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get epoch => $composableBuilder(
    column: $table.epoch,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageUnclassifiedReceiptsTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedReceiptsTable> {
  $$UsageUnclassifiedReceiptsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get engine =>
      $composableBuilder(column: $table.engine, builder: (column) => column);

  GeneratedColumn<String> get epoch =>
      $composableBuilder(column: $table.epoch, builder: (column) => column);

  GeneratedColumn<int> get sequence =>
      $composableBuilder(column: $table.sequence, builder: (column) => column);

  GeneratedColumn<int> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<int> get hour =>
      $composableBuilder(column: $table.hour, builder: (column) => column);

  GeneratedColumn<int> get up =>
      $composableBuilder(column: $table.up, builder: (column) => column);

  GeneratedColumn<int> get down =>
      $composableBuilder(column: $table.down, builder: (column) => column);
}

class $$UsageUnclassifiedReceiptsTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageUnclassifiedReceiptsTable,
          UsageUnclassifiedReceiptRow,
          $$UsageUnclassifiedReceiptsTableFilterComposer,
          $$UsageUnclassifiedReceiptsTableOrderingComposer,
          $$UsageUnclassifiedReceiptsTableAnnotationComposer,
          $$UsageUnclassifiedReceiptsTableCreateCompanionBuilder,
          $$UsageUnclassifiedReceiptsTableUpdateCompanionBuilder,
          (
            UsageUnclassifiedReceiptRow,
            BaseReferences<
              _$UsageDatabase,
              $UsageUnclassifiedReceiptsTable,
              UsageUnclassifiedReceiptRow
            >,
          ),
          UsageUnclassifiedReceiptRow,
          PrefetchHooks Function()
        > {
  $$UsageUnclassifiedReceiptsTableTableManager(
    _$UsageDatabase db,
    $UsageUnclassifiedReceiptsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageUnclassifiedReceiptsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$UsageUnclassifiedReceiptsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$UsageUnclassifiedReceiptsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> engine = const Value.absent(),
                Value<String> epoch = const Value.absent(),
                Value<int> sequence = const Value.absent(),
                Value<int> day = const Value.absent(),
                Value<int> hour = const Value.absent(),
                Value<int> up = const Value.absent(),
                Value<int> down = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedReceiptsCompanion(
                engine: engine,
                epoch: epoch,
                sequence: sequence,
                day: day,
                hour: hour,
                up: up,
                down: down,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String engine,
                required String epoch,
                required int sequence,
                required int day,
                required int hour,
                required int up,
                required int down,
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedReceiptsCompanion.insert(
                engine: engine,
                epoch: epoch,
                sequence: sequence,
                day: day,
                hour: hour,
                up: up,
                down: down,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $UsageUnclassifiedReceiptsTable,
                    UsageUnclassifiedReceiptRow
                  >(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageUnclassifiedReceiptsTable,
                    UsageUnclassifiedReceiptRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageUnclassifiedReceiptsTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageUnclassifiedReceiptsTable,
      UsageUnclassifiedReceiptRow,
      $$UsageUnclassifiedReceiptsTableFilterComposer,
      $$UsageUnclassifiedReceiptsTableOrderingComposer,
      $$UsageUnclassifiedReceiptsTableAnnotationComposer,
      $$UsageUnclassifiedReceiptsTableCreateCompanionBuilder,
      $$UsageUnclassifiedReceiptsTableUpdateCompanionBuilder,
      (
        UsageUnclassifiedReceiptRow,
        BaseReferences<
          _$UsageDatabase,
          $UsageUnclassifiedReceiptsTable,
          UsageUnclassifiedReceiptRow
        >,
      ),
      UsageUnclassifiedReceiptRow,
      PrefetchHooks Function()
    >;
typedef $$UsageUnclassifiedEpochsTableCreateCompanionBuilder =
    UsageUnclassifiedEpochsCompanion Function({
      required String engine,
      required String epoch,
      required bool retired,
      Value<int> rowid,
    });
typedef $$UsageUnclassifiedEpochsTableUpdateCompanionBuilder =
    UsageUnclassifiedEpochsCompanion Function({
      Value<String> engine,
      Value<String> epoch,
      Value<bool> retired,
      Value<int> rowid,
    });

class $$UsageUnclassifiedEpochsTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedEpochsTable> {
  $$UsageUnclassifiedEpochsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get epoch => $composableBuilder(
    column: $table.epoch,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get retired => $composableBuilder(
    column: $table.retired,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageUnclassifiedEpochsTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedEpochsTable> {
  $$UsageUnclassifiedEpochsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get epoch => $composableBuilder(
    column: $table.epoch,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get retired => $composableBuilder(
    column: $table.retired,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageUnclassifiedEpochsTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedEpochsTable> {
  $$UsageUnclassifiedEpochsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get engine =>
      $composableBuilder(column: $table.engine, builder: (column) => column);

  GeneratedColumn<String> get epoch =>
      $composableBuilder(column: $table.epoch, builder: (column) => column);

  GeneratedColumn<bool> get retired =>
      $composableBuilder(column: $table.retired, builder: (column) => column);
}

class $$UsageUnclassifiedEpochsTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageUnclassifiedEpochsTable,
          UsageUnclassifiedEpochRow,
          $$UsageUnclassifiedEpochsTableFilterComposer,
          $$UsageUnclassifiedEpochsTableOrderingComposer,
          $$UsageUnclassifiedEpochsTableAnnotationComposer,
          $$UsageUnclassifiedEpochsTableCreateCompanionBuilder,
          $$UsageUnclassifiedEpochsTableUpdateCompanionBuilder,
          (
            UsageUnclassifiedEpochRow,
            BaseReferences<
              _$UsageDatabase,
              $UsageUnclassifiedEpochsTable,
              UsageUnclassifiedEpochRow
            >,
          ),
          UsageUnclassifiedEpochRow,
          PrefetchHooks Function()
        > {
  $$UsageUnclassifiedEpochsTableTableManager(
    _$UsageDatabase db,
    $UsageUnclassifiedEpochsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageUnclassifiedEpochsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$UsageUnclassifiedEpochsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$UsageUnclassifiedEpochsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> engine = const Value.absent(),
                Value<String> epoch = const Value.absent(),
                Value<bool> retired = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedEpochsCompanion(
                engine: engine,
                epoch: epoch,
                retired: retired,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String engine,
                required String epoch,
                required bool retired,
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedEpochsCompanion.insert(
                engine: engine,
                epoch: epoch,
                retired: retired,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $UsageUnclassifiedEpochsTable,
                    UsageUnclassifiedEpochRow
                  >(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageUnclassifiedEpochsTable,
                    UsageUnclassifiedEpochRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageUnclassifiedEpochsTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageUnclassifiedEpochsTable,
      UsageUnclassifiedEpochRow,
      $$UsageUnclassifiedEpochsTableFilterComposer,
      $$UsageUnclassifiedEpochsTableOrderingComposer,
      $$UsageUnclassifiedEpochsTableAnnotationComposer,
      $$UsageUnclassifiedEpochsTableCreateCompanionBuilder,
      $$UsageUnclassifiedEpochsTableUpdateCompanionBuilder,
      (
        UsageUnclassifiedEpochRow,
        BaseReferences<
          _$UsageDatabase,
          $UsageUnclassifiedEpochsTable,
          UsageUnclassifiedEpochRow
        >,
      ),
      UsageUnclassifiedEpochRow,
      PrefetchHooks Function()
    >;
typedef $$UsageUnclassifiedHoursTableCreateCompanionBuilder =
    UsageUnclassifiedHoursCompanion Function({
      required String engine,
      required int day,
      required int hour,
      required int up,
      required int down,
      Value<int> rowid,
    });
typedef $$UsageUnclassifiedHoursTableUpdateCompanionBuilder =
    UsageUnclassifiedHoursCompanion Function({
      Value<String> engine,
      Value<int> day,
      Value<int> hour,
      Value<int> up,
      Value<int> down,
      Value<int> rowid,
    });

class $$UsageUnclassifiedHoursTableFilterComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedHoursTable> {
  $$UsageUnclassifiedHoursTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageUnclassifiedHoursTableOrderingComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedHoursTable> {
  $$UsageUnclassifiedHoursTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get engine => $composableBuilder(
    column: $table.engine,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get hour => $composableBuilder(
    column: $table.hour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get up => $composableBuilder(
    column: $table.up,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get down => $composableBuilder(
    column: $table.down,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageUnclassifiedHoursTableAnnotationComposer
    extends Composer<_$UsageDatabase, $UsageUnclassifiedHoursTable> {
  $$UsageUnclassifiedHoursTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get engine =>
      $composableBuilder(column: $table.engine, builder: (column) => column);

  GeneratedColumn<int> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<int> get hour =>
      $composableBuilder(column: $table.hour, builder: (column) => column);

  GeneratedColumn<int> get up =>
      $composableBuilder(column: $table.up, builder: (column) => column);

  GeneratedColumn<int> get down =>
      $composableBuilder(column: $table.down, builder: (column) => column);
}

class $$UsageUnclassifiedHoursTableTableManager
    extends
        RootTableManager<
          _$UsageDatabase,
          $UsageUnclassifiedHoursTable,
          UsageUnclassifiedHourRow,
          $$UsageUnclassifiedHoursTableFilterComposer,
          $$UsageUnclassifiedHoursTableOrderingComposer,
          $$UsageUnclassifiedHoursTableAnnotationComposer,
          $$UsageUnclassifiedHoursTableCreateCompanionBuilder,
          $$UsageUnclassifiedHoursTableUpdateCompanionBuilder,
          (
            UsageUnclassifiedHourRow,
            BaseReferences<
              _$UsageDatabase,
              $UsageUnclassifiedHoursTable,
              UsageUnclassifiedHourRow
            >,
          ),
          UsageUnclassifiedHourRow,
          PrefetchHooks Function()
        > {
  $$UsageUnclassifiedHoursTableTableManager(
    _$UsageDatabase db,
    $UsageUnclassifiedHoursTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageUnclassifiedHoursTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$UsageUnclassifiedHoursTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$UsageUnclassifiedHoursTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> engine = const Value.absent(),
                Value<int> day = const Value.absent(),
                Value<int> hour = const Value.absent(),
                Value<int> up = const Value.absent(),
                Value<int> down = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedHoursCompanion(
                engine: engine,
                day: day,
                hour: hour,
                up: up,
                down: down,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String engine,
                required int day,
                required int hour,
                required int up,
                required int down,
                Value<int> rowid = const Value.absent(),
              }) => UsageUnclassifiedHoursCompanion.insert(
                engine: engine,
                day: day,
                hour: hour,
                up: up,
                down: down,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $UsageUnclassifiedHoursTable,
                    UsageUnclassifiedHourRow
                  >(table),
                  BaseReferences<
                    _$UsageDatabase,
                    $UsageUnclassifiedHoursTable,
                    UsageUnclassifiedHourRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageUnclassifiedHoursTableProcessedTableManager =
    ProcessedTableManager<
      _$UsageDatabase,
      $UsageUnclassifiedHoursTable,
      UsageUnclassifiedHourRow,
      $$UsageUnclassifiedHoursTableFilterComposer,
      $$UsageUnclassifiedHoursTableOrderingComposer,
      $$UsageUnclassifiedHoursTableAnnotationComposer,
      $$UsageUnclassifiedHoursTableCreateCompanionBuilder,
      $$UsageUnclassifiedHoursTableUpdateCompanionBuilder,
      (
        UsageUnclassifiedHourRow,
        BaseReferences<
          _$UsageDatabase,
          $UsageUnclassifiedHoursTable,
          UsageUnclassifiedHourRow
        >,
      ),
      UsageUnclassifiedHourRow,
      PrefetchHooks Function()
    >;

class $UsageDatabaseManager {
  final _$UsageDatabase _db;
  $UsageDatabaseManager(this._db);
  $$UsageHoursTableTableManager get usageHours =>
      $$UsageHoursTableTableManager(_db, _db.usageHours);
  $$UsageRecordsTableTableManager get usageRecords =>
      $$UsageRecordsTableTableManager(_db, _db.usageRecords);
  $$UsageMarksTableTableManager get usageMarks =>
      $$UsageMarksTableTableManager(_db, _db.usageMarks);
  $$UsageUnclassifiedReceiptsTableTableManager get usageUnclassifiedReceipts =>
      $$UsageUnclassifiedReceiptsTableTableManager(
        _db,
        _db.usageUnclassifiedReceipts,
      );
  $$UsageUnclassifiedEpochsTableTableManager get usageUnclassifiedEpochs =>
      $$UsageUnclassifiedEpochsTableTableManager(
        _db,
        _db.usageUnclassifiedEpochs,
      );
  $$UsageUnclassifiedHoursTableTableManager get usageUnclassifiedHours =>
      $$UsageUnclassifiedHoursTableTableManager(
        _db,
        _db.usageUnclassifiedHours,
      );
}
