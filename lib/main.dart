// Security Monitor — Flutter app
//
// Firestore collection: "findings"
// Each document shape:
//   {
//     repo:     String    — "owner/repo-name"
//     keyword:  String    — matched keyword, e.g. "supply-chain attack"
//     url:      String    — GitHub URL of the finding
//     date:     Timestamp
//     severity: String    — "critical" | "high" | "medium" | "low"
//     snippet:  String    — text excerpt around the keyword
//   }
//
// IMPORTANT: Add your google-services.json to android/app/ before building.
// Run `flutterfire configure` or use the Firebase console to generate it.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(const SecurityMonitorApp());
}

// ---------------------------------------------------------------------------
// App shell
// ---------------------------------------------------------------------------

class SecurityMonitorApp extends StatelessWidget {
  const SecurityMonitorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Security Monitor',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(),
      home: const FindingsScreen(),
    );
  }

  ThemeData _buildTheme() {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF1565C0),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF0D1117),
      cardTheme: CardTheme(
        color: const Color(0xFF161B22),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFF30363D), width: 1),
        ),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF161B22),
        foregroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Data model
// ---------------------------------------------------------------------------

class Finding {
  final String id;
  final String repo;
  final String keyword;
  final String url;
  final DateTime date;
  final String severity;
  final String snippet;

  const Finding({
    required this.id,
    required this.repo,
    required this.keyword,
    required this.url,
    required this.date,
    required this.severity,
    required this.snippet,
  });

  factory Finding.fromDoc(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return Finding(
      id: doc.id,
      repo: data['repo'] as String? ?? 'Unknown repo',
      keyword: data['keyword'] as String? ?? '',
      url: data['url'] as String? ?? '',
      date: (data['date'] as Timestamp?)?.toDate() ?? DateTime.now(),
      severity: (data['severity'] as String? ?? 'low').toLowerCase(),
      snippet: data['snippet'] as String? ?? '',
    );
  }

  /// Severity as a sortable integer (higher = more severe).
  int get severityRank {
    switch (severity) {
      case 'critical':
        return 4;
      case 'high':
        return 3;
      case 'medium':
        return 2;
      case 'low':
        return 1;
      default:
        return 0;
    }
  }
}

// ---------------------------------------------------------------------------
// Severity helpers
// ---------------------------------------------------------------------------

Color severityColor(String severity) {
  switch (severity) {
    case 'critical':
      return const Color(0xFFEF5350); // red-400
    case 'high':
      return const Color(0xFFFF7043); // deep-orange-400
    case 'medium':
      return const Color(0xFFFFCA28); // amber-400
    case 'low':
      return const Color(0xFF66BB6A); // green-400
    default:
      return const Color(0xFF78909C); // grey
  }
}

String severityLabel(String severity) {
  switch (severity) {
    case 'critical':
      return 'CRITICAL';
    case 'high':
      return 'HIGH';
    case 'medium':
      return 'MEDIUM';
    case 'low':
      return 'LOW';
    default:
      return 'UNKNOWN';
  }
}

IconData severityIcon(String severity) {
  switch (severity) {
    case 'critical':
      return Icons.dangerous_rounded;
    case 'high':
      return Icons.warning_rounded;
    case 'medium':
      return Icons.info_rounded;
    case 'low':
      return Icons.check_circle_rounded;
    default:
      return Icons.help_rounded;
  }
}

// ---------------------------------------------------------------------------
// Main screen
// ---------------------------------------------------------------------------

class FindingsScreen extends StatefulWidget {
  const FindingsScreen({super.key});

  @override
  State<FindingsScreen> createState() => _FindingsScreenState();
}

class _FindingsScreenState extends State<FindingsScreen> {
  static const _dateFormat = 'MMM d, yyyy — HH:mm';

  // Filter: null = show all, else only matching severity
  String? _filterSeverity;

  Stream<List<Finding>> _findingsStream() {
    // Only show findings from the last 7 days.
    // Firestore will auto-delete nothing on its own — use a TTL policy in the
    // Firebase console (field: "date", TTL duration: 7 days) for server-side cleanup.
    final cutoff = Timestamp.fromDate(
      DateTime.now().subtract(const Duration(days: 7)),
    );
    return FirebaseFirestore.instance
        .collection('findings')
        .where('date', isGreaterThan: cutoff)
        .orderBy('date', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(Finding.fromDoc).toList());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _buildAppBar(),
      body: StreamBuilder<List<Finding>>(
        stream: _findingsStream(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _buildError(snapshot.error.toString());
          }

          final all = snapshot.data ?? [];
          final filtered =
              _filterSeverity == null
                  ? all
                  : all.where((f) => f.severity == _filterSeverity).toList();

          if (all.isEmpty) return _buildEmptyState();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSummaryBar(all),
              _buildFilterRow(all),
              Expanded(
                child:
                    filtered.isEmpty
                        ? _buildNoMatchState()
                        : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: filtered.length,
                          itemBuilder:
                              (_, i) => _FindingCard(finding: filtered[i]),
                        ),
              ),
            ],
          );
        },
      ),
    );
  }

  AppBar _buildAppBar() {
    return AppBar(
      title: Row(
        children: [
          const Icon(Icons.shield_rounded, color: Color(0xFF58A6FF), size: 22),
          const SizedBox(width: 8),
          const Text(
            'Security Monitor',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
        ],
      ),
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: Color(0xFF30363D)),
      ),
    );
  }

  Widget _buildSummaryBar(List<Finding> findings) {
    final counts = <String, int>{
      'critical': 0,
      'high': 0,
      'medium': 0,
      'low': 0,
    };
    for (final f in findings) {
      counts[f.severity] = (counts[f.severity] ?? 0) + 1;
    }

    return Container(
      color: const Color(0xFF161B22),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Text(
            '${findings.length} finding${findings.length == 1 ? '' : 's'}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 13,
            ),
          ),
          const Spacer(),
          for (final sev in ['critical', 'high', 'medium', 'low'])
            if ((counts[sev] ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: _SeverityCount(severity: sev, count: counts[sev]!),
              ),
        ],
      ),
    );
  }

  Widget _buildFilterRow(List<Finding> findings) {
    final severities =
        [
          'critical',
          'high',
          'medium',
          'low',
        ].where((s) => findings.any((f) => f.severity == s)).toList();

    if (severities.length <= 1) return const SizedBox.shrink();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          _FilterChip(
            label: 'All',
            selected: _filterSeverity == null,
            color: const Color(0xFF58A6FF),
            onTap: () => setState(() => _filterSeverity = null),
          ),
          for (final sev in severities)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _FilterChip(
                label: severityLabel(sev),
                selected: _filterSeverity == sev,
                color: severityColor(sev),
                onTap:
                    () => setState(
                      () =>
                          _filterSeverity = _filterSeverity == sev ? null : sev,
                    ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 64,
            color: severityColor('low'),
          ),
          const SizedBox(height: 16),
          const Text(
            'All clear',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'No supply-chain findings detected yet.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
          ),
        ],
      ),
    );
  }

  Widget _buildNoMatchState() {
    return Center(
      child: Text(
        'No ${severityLabel(_filterSeverity ?? '')} findings.',
        style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
      ),
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFEF5350),
              size: 48,
            ),
            const SizedBox(height: 12),
            const Text(
              'Failed to load findings',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Finding card
// ---------------------------------------------------------------------------

class _FindingCard extends StatelessWidget {
  const _FindingCard({required this.finding});

  final Finding finding;

  @override
  Widget build(BuildContext context) {
    final color = severityColor(finding.severity);
    final dateStr = DateFormat(
      _FindingsScreenState._dateFormat,
    ).format(finding.date);
    final hasUrl = finding.url.isNotEmpty;
    final hasSnippet = finding.snippet.isNotEmpty;

    return Card(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Left severity stripe
            Container(
              width: 4,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(10),
                  bottomLeft: Radius.circular(10),
                ),
              ),
            ),

            // Card content
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Severity badge + date
                    Row(
                      children: [
                        _SeverityBadge(severity: finding.severity),
                        const Spacer(),
                        Text(
                          dateStr,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.4),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // Repo name
                    Text(
                      finding.repo,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 4),

                    // Keyword chip
                    Row(
                      children: [
                        Icon(
                          Icons.key_rounded,
                          size: 13,
                          color: color.withValues(alpha: 0.8),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            finding.keyword,
                            style: TextStyle(
                              color: color.withValues(alpha: 0.9),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Snippet (if present)
                    if (hasSnippet) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Text(
                          finding.snippet,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                    ],

                    // URL link
                    if (hasUrl) ...[
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () => _openUrl(finding.url),
                        child: Row(
                          children: [
                            Icon(
                              Icons.open_in_new_rounded,
                              size: 13,
                              color: const Color(0xFF58A6FF),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                finding.url,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF58A6FF),
                                  fontSize: 12,
                                  decoration: TextDecoration.underline,
                                  decorationColor: Color(0xFF58A6FF),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

// ---------------------------------------------------------------------------
// Small reusable widgets
// ---------------------------------------------------------------------------

class _SeverityBadge extends StatelessWidget {
  const _SeverityBadge({required this.severity});

  final String severity;

  @override
  Widget build(BuildContext context) {
    final color = severityColor(severity);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(severityIcon(severity), size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            severityLabel(severity),
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _SeverityCount extends StatelessWidget {
  const _SeverityCount({required this.severity, required this.count});

  final String severity;
  final int count;

  @override
  Widget build(BuildContext context) {
    final color = severityColor(severity);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$count ${severityLabel(severity).toLowerCase()}',
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? color : Colors.white.withValues(alpha: 0.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? color : Colors.white.withValues(alpha: 0.6),
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
