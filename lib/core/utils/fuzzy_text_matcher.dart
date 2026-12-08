import 'dart:math' as math;

class WeightedTextField {
  final String text;
  final double weight;
  final bool isIdentifier;

  const WeightedTextField({
    required this.text,
    this.weight = 1.0,
    this.isIdentifier = false,
  });
}

/// Pure-Dart text similarity and typo-tolerant matching utilities.
class FuzzyTextMatcher {
  const FuzzyTextMatcher._();

  static final RegExp _separatorRegex = RegExp(r'[\s\-_/.,;:()]+');
  static final RegExp _nonAlnumRegex = RegExp(r'[^a-z0-9\s]+');
  static final RegExp _digitRegex = RegExp(r'\d');

  static String normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll(_nonAlnumRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String compact(String input) {
    return input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  /// Splits [input] into normalized tokens, preserving joined variants of
  /// hyphenated/slashed codes like `10w-30` -> `['10w', '30', '10w30']`.
  static List<String> tokenize(String input) {
    final lower = input.toLowerCase().trim();
    if (lower.isEmpty) return const [];

    final tokens = <String>{};
    for (final rawChunk in lower.split(RegExp(r'\s+'))) {
      final cleanedChunk = rawChunk.replaceAll(RegExp(r'[^a-z0-9\-_/]'), '');
      if (cleanedChunk.isEmpty) continue;

      final compactChunk = compact(cleanedChunk);
      if (compactChunk.isNotEmpty) {
        tokens.add(compactChunk);
      }

      for (final sub in cleanedChunk.split(_separatorRegex)) {
        final cleanSub = compact(sub);
        if (cleanSub.isNotEmpty) {
          tokens.add(cleanSub);
        }
      }
    }
    return tokens.toList(growable: false);
  }

  /// Computes Optimal String Alignment (restricted Damerau-Levenshtein) distance.
  static int damerauLevenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final m = a.length;
    final n = b.length;
    final d = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

    for (var i = 0; i <= m; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= n; j++) {
      d[0][j] = j;
    }

    for (var i = 1; i <= m; i++) {
      for (var j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var val = math.min(
          d[i - 1][j] + 1,
          math.min(d[i][j - 1] + 1, d[i - 1][j - 1] + cost),
        );
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          val = math.min(val, d[i - 2][j - 2] + 1);
        }
        d[i][j] = val;
      }
    }
    return d[m][n];
  }

  /// Character trigram (or bigram for <3 chars) Dice similarity in [0.0, 1.0].
  static double ngramSimilarity(String a, String b) {
    final ca = compact(a);
    final cb = compact(b);
    if (ca.isEmpty || cb.isEmpty) return 0.0;
    if (ca == cb) return 1.0;

    final n = math.min(ca.length, cb.length) < 3 ? 2 : 3;
    if (ca.length < n || cb.length < n) {
      return ca.contains(cb) || cb.contains(ca) ? 0.6 : 0.0;
    }

    final gramsA = _ngrams(ca, n);
    final gramsB = _ngrams(cb, n);
    if (gramsA.isEmpty || gramsB.isEmpty) return 0.0;

    var intersection = 0;
    for (final g in gramsA) {
      if (gramsB.contains(g)) intersection++;
    }
    return (2.0 * intersection) / (gramsA.length + gramsB.length);
  }

  static Set<String> _ngrams(String s, int n) {
    final result = <String>{};
    for (var i = 0; i <= s.length - n; i++) {
      result.add(s.substring(i, i + n));
    }
    return result;
  }

  /// Scores a query against weighted candidate fields. Returns 0.0 when below threshold.
  static double scoreQueryMatch({
    required String query,
    required List<WeightedTextField> fields,
  }) {
    final normalizedQuery = normalize(query);
    final compactQuery = compact(query);
    if (normalizedQuery.isEmpty && compactQuery.isEmpty) {
      return 0.0;
    }

    final queryTokens = tokenize(query);
    if (queryTokens.isEmpty) return 0.0;

    final fieldEntries = <_PreparedField>[];
    for (final f in fields) {
      final norm = normalize(f.text);
      final comp = compact(f.text);
      if (norm.isEmpty && comp.isEmpty) continue;
      fieldEntries.add(
        _PreparedField(
          normalized: norm,
          compacted: comp,
          tokens: tokenize(f.text),
          weight: f.weight,
          isIdentifier: f.isIdentifier,
        ),
      );
    }
    if (fieldEntries.isEmpty) return 0.0;

    var wholePhraseBonus = 0.0;
    for (final field in fieldEntries) {
      if (field.isIdentifier && field.compacted == compactQuery) {
        wholePhraseBonus = math.max(wholePhraseBonus, 0.8 * field.weight);
      } else if (field.normalized == normalizedQuery) {
        wholePhraseBonus = math.max(wholePhraseBonus, 0.6 * field.weight);
      } else if (field.isIdentifier &&
          compactQuery.length >= 2 &&
          field.compacted.startsWith(compactQuery)) {
        wholePhraseBonus = math.max(wholePhraseBonus, 0.45 * field.weight);
      } else if (normalizedQuery.length >= 2 &&
          field.normalized.contains(normalizedQuery)) {
        wholePhraseBonus = math.max(wholePhraseBonus, 0.30 * field.weight);
      } else if (compactQuery.length >= 3 &&
          field.compacted.contains(compactQuery)) {
        wholePhraseBonus = math.max(wholePhraseBonus, 0.25 * field.weight);
      }
    }

    var tokenScoreSum = 0.0;
    var matchedTokens = 0;
    for (final qToken in queryTokens) {
      var bestForToken = 0.0;
      for (final field in fieldEntries) {
        final rawMatch = _scoreTokenAgainstField(qToken, field);
        final weighted = rawMatch * field.weight;
        if (weighted > bestForToken) {
          bestForToken = weighted;
        }
      }
      if (bestForToken >= 0.42) {
        matchedTokens++;
        tokenScoreSum += bestForToken;
      }
    }

    // Require all tokens to match when <= 2 tokens, or at least 2/3 for longer queries,
    // unless a strong whole-phrase/identifier match occurred.
    final requiredMatches = queryTokens.length <= 2
        ? queryTokens.length
        : ((queryTokens.length * 2) / 3).ceil();

    if (matchedTokens < requiredMatches && wholePhraseBonus < 0.35) {
      return 0.0;
    }

    final coverage = matchedTokens / queryTokens.length;
    final avgTokenScore = tokenScoreSum / queryTokens.length;
    final finalScore = (avgTokenScore * coverage) + wholePhraseBonus;
    return finalScore >= 0.42 ? finalScore : 0.0;
  }

  /// Symmetric token + trigram similarity between two phrases in [0.0, 1.0].
  static double phraseSimilarity(String a, String b) {
    final tokensA = tokenize(a);
    final tokensB = tokenize(b);
    if (tokensA.isEmpty || tokensB.isEmpty) return 0.0;

    final forward = _directedTokenSimilarity(tokensA, tokensB);
    final backward = _directedTokenSimilarity(tokensB, tokensA);
    final tokenScore = (forward + backward) / 2.0;
    final trigramScore = ngramSimilarity(a, b);
    return (0.72 * tokenScore) + (0.28 * trigramScore);
  }

  static double _directedTokenSimilarity(
    List<String> source,
    List<String> target,
  ) {
    var sum = 0.0;
    for (final s in source) {
      var best = 0.0;
      for (final t in target) {
        final score = _singleTokenSimilarity(s, t);
        if (score > best) best = score;
      }
      sum += best;
    }
    return sum / source.length;
  }

  static double _scoreTokenAgainstField(
    String qToken,
    _PreparedField field,
  ) {
    var best = 0.0;
    for (final cToken in field.tokens) {
      final s = _singleTokenSimilarity(qToken, cToken);
      if (s > best) best = s;
    }
    if (best < 0.7 &&
        qToken.length >= 3 &&
        field.compacted.contains(qToken)) {
      best = math.max(best, 0.75);
    }
    return best;
  }

  static double _singleTokenSimilarity(String qToken, String cToken) {
    if (qToken == cToken) return 1.0;

    if (qToken.length >= 2 && cToken.startsWith(qToken)) {
      final ratio = qToken.length / cToken.length;
      return 0.80 + (0.15 * ratio);
    }

    if (qToken.length >= 3 && cToken.contains(qToken)) {
      return 0.74;
    }

    // Never edit-distance fuzz tokens containing digits (e.g. 10w30 vs 10w40, part codes).
    final hasDigits =
        _digitRegex.hasMatch(qToken) || _digitRegex.hasMatch(cToken);
    if (hasDigits) {
      return 0.0;
    }

    if (qToken.length < 3 || cToken.length < 3) {
      return 0.0;
    }

    final maxLen = math.max(qToken.length, cToken.length);
    final maxAllowedDist = maxLen >= 6 ? 2 : 1;
    if ((qToken.length - cToken.length).abs() > maxAllowedDist) {
      return 0.0;
    }

    final dist = damerauLevenshtein(qToken, cToken);
    if (dist <= maxAllowedDist) {
      final editRatio = 1.0 - (dist / maxLen);
      return 0.55 + (0.25 * editRatio);
    }

    final gramSim = ngramSimilarity(qToken, cToken);
    return gramSim >= 0.55 ? 0.60 * gramSim : 0.0;
  }
}

class _PreparedField {
  final String normalized;
  final String compacted;
  final List<String> tokens;
  final double weight;
  final bool isIdentifier;

  const _PreparedField({
    required this.normalized,
    required this.compacted,
    required this.tokens,
    required this.weight,
    required this.isIdentifier,
  });
}
