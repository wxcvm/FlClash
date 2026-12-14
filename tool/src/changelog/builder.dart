import 'dart:convert';
import 'dart:io';

import 'git.dart';
import 'models.dart';
import 'parser.dart';
import 'render.dart';

/// Versions up to and including this tag are frozen: they predate the
/// structured pipeline and are kept verbatim at the bottom of `CHANGELOG.md`.
const frozenBoundaryTag = 'v0.8.96';

/// Published upstream release boundaries retained by the fork's ancestry.
/// They substitute missing historical tags, never existing repository tags.
/// Source: concord-net/FlClash, refs/tags/v0.8.96 through refs/tags/v0.9.4.
const legacyReleaseCommits = <String, String>{
  'v0.9.4': '89791d7c11978bf9b580ba71bffcb00506a17659',
  'v0.9.3': 'be84736605527034689c95bf27828ff27d912c5e',
  'v0.9.2': '7fd417fb9a9a277c6a9339a8ac87f907df7c25f7',
  'v0.9.1': '8d4f9744948751f1273fe871e1d05276fac09b0e',
  'v0.9.0': '03f955382409a4a7ac1f3f92e46d9fcc6d39f106',
  'v0.8.99': '68c71b8ef9b7486a224972eb371ff153c6b2de0f',
  'v0.8.98': '7c61c90ac20493b474d19c75ec96262b478b4b88',
  'v0.8.97': 'db0388057962e83958dd355bc41fc22bfa1e901a',
  'v0.8.96': 'e2f678909dd9738015a5c032a8e25288ed79d4f1',
};

const changelogDataPath = 'changelog.json';

const changelogMarkdownPath = 'CHANGELOG.md';

class PendingVersion {
  const PendingVersion({
    required this.version,
    required this.date,
    this.prerelease = false,
  });

  final String version;
  final String date;
  final bool prerelease;

  String get tag => 'v$version';
}

class ChangelogBuildResult {
  const ChangelogBuildResult({
    required this.changelog,
    required this.warnings,
    this.commitIdsByTag = const <String, Set<String>>{},
  });

  final Changelog changelog;
  final List<String> warnings;

  /// Short hashes of every commit that fed each version, including the ones
  /// that produced no entry. `verify` uses it to allow hand written entries as
  /// long as they point at a commit that really is in the version's range.
  final Map<String, Set<String>> commitIdsByTag;
}

class ChangelogBuilder {
  ChangelogBuilder(
    this.git, {
    this.boundary = frozenBoundaryTag,
    this.legacyReleases = legacyReleaseCommits,
  });

  final Git git;
  final String boundary;
  final Map<String, String> legacyReleases;

  /// A stable version [recorded] already holds is kept as written, so wording,
  /// merges and omissions edited after a release survive the next one.
  ChangelogBuildResult build({PendingVersion? pending, Changelog? recorded}) {
    final kept = <String, ChangelogVersion>{
      for (final version in recorded?.versions ?? const <ChangelogVersion>[])
        if (!version.prerelease) version.tag: version,
    };
    final boundaryTag = VersionTag.tryParse(boundary);
    final revisions = <String, String>{
      for (final tag in git.stableTags()) tag.name: tag.name,
    };
    if (boundary == frozenBoundaryTag) {
      for (final entry in legacyReleases.entries) {
        if (!git.tagExists(entry.key) && git.isAncestor(entry.value, 'HEAD')) {
          revisions[entry.key] = entry.value;
        }
      }
    }
    final stable =
        revisions.keys
            .map(VersionTag.tryParse)
            .whereType<VersionTag>()
            .where(
              (tag) => boundaryTag == null || tag.compareTo(boundaryTag) > 0,
            )
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final boundaryRevision = boundaryTag == null
        ? null
        : revisions[boundaryTag.name] ?? boundaryTag.name;
    final parser = ChangelogParser();
    final versions = <ChangelogVersion>[];
    final commitIdsByTag = <String, Set<String>>{};

    if (pending != null && !git.tagExists(pending.tag)) {
      final commits = git.commits(
        from: stable.isEmpty ? boundaryRevision : revisions[stable.first.name],
        to: 'HEAD',
      );
      commitIdsByTag[pending.tag] = _idsOf(commits);
      versions.add(
        ChangelogVersion(
          version: pending.version,
          tag: pending.tag,
          date: pending.date,
          prerelease: pending.prerelease,
          groups: groupItems(parser.parseAll(commits)),
        ),
      );
    }

    for (var index = 0; index < stable.length; index++) {
      final tag = stable[index];
      final previous = index + 1 < stable.length
          ? revisions[stable[index + 1].name]
          : boundaryRevision;
      final revision = revisions[tag.name]!;
      if (previous != null &&
          previous == legacyReleases[boundary] &&
          !git.isAncestor(previous, revision)) {
        throw GitException('Frozen changelog boundary is outside ${tag.name}');
      }
      final commits = git.commits(from: previous, to: revision);
      commitIdsByTag[tag.name] = _idsOf(commits);
      final existing = kept[tag.name];
      if (existing != null) {
        versions.add(existing);
        continue;
      }
      versions.add(
        ChangelogVersion(
          version: tag.version,
          tag: tag.name,
          date: git.tagDate(revision),
          groups: groupItems(parser.parseAll(commits)),
        ),
      );
    }

    return ChangelogBuildResult(
      changelog: Changelog(versions: versions),
      warnings: parser.warnings,
      commitIdsByTag: commitIdsByTag,
    );
  }

  Set<String> _idsOf(List<RawCommit> commits) =>
      commits.map((commit) => commit.shortHash).toSet();
}

final _frozenComment = RegExp(r'\s*<!--.*?-->', dotAll: true);

/// End of the generated head: the frozen marker plus whatever comment lines
/// follow it. Matching comments by shape rather than by text means the note can
/// be reworded without stranding the previous wording in the frozen tail.
int _frozenBoundary(String content) {
  final markerIndex = content.indexOf(changelogFrozenMarker);
  if (markerIndex < 0) {
    return -1;
  }
  var cursor = markerIndex + changelogFrozenMarker.length;
  while (true) {
    final match = _frozenComment.matchAsPrefix(content, cursor);
    if (match == null) {
      return cursor;
    }
    cursor = match.end;
  }
}

String mergeMarkdown(String rendered, String existing) {
  final boundary = _frozenBoundary(existing);
  if (boundary < 0) {
    var tail = existing.trimLeft();
    if (tail.startsWith(changelogTitle)) {
      tail = tail.substring(changelogTitle.length).trimLeft();
    }
    return '$rendered$tail';
  }
  return '$rendered${existing.substring(boundary).trimLeft()}';
}

String markdownHead(String content) {
  final boundary = _frozenBoundary(content);
  return boundary < 0 ? content : content.substring(0, boundary);
}

/// Tags [derived] has a version for that [recorded] never wrote down.
///
/// This is what catches a release tagged without running `release` first. The
/// entry-by-entry checks in `verify` only look at versions both sides have, so
/// a version missing from `changelog.json` outright would otherwise pass and
/// only surface at the end of the release, when `render` finds no notes for the
/// tag being published.
List<String> missingReleaseTags(Changelog recorded, Changelog derived) {
  final known = <String>{for (final version in recorded.versions) version.tag};
  return <String>[
    for (final version in derived.versions)
      if (!known.contains(version.tag)) version.tag,
  ];
}

String encodeChangelog(Changelog changelog) =>
    '${const JsonEncoder.withIndent('  ').convert(changelog.toJson())}\n';

Changelog decodeChangelog(String source) =>
    Changelog.fromJson(jsonDecode(source) as Map<String, dynamic>);

String readPubspecVersion(String pubspec) {
  final match = RegExp(
    r'^version:\s*(\d+\.\d+\.\d+)',
    multiLine: true,
  ).firstMatch(pubspec);
  if (match == null) {
    throw StateError('No version found in pubspec.yaml');
  }
  return match.group(1)!;
}

String today() {
  final now = DateTime.now();
  final month = now.month.toString().padLeft(2, '0');
  final day = now.day.toString().padLeft(2, '0');
  return '${now.year}-$month-$day';
}

File resolve(String root, String path) {
  final separator = Platform.pathSeparator;
  if (path.startsWith(separator) || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) {
    return File(path);
  }
  return File('$root$separator$path');
}
