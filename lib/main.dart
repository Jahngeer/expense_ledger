import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ExpenseLedgerApp());
}

// ---------------------------------------------------------------------------
// Brand constants and formatting helpers
// ---------------------------------------------------------------------------

const Color _brandTeal = Color(0xFF006D77);
const Color _brandIndigo = Color(0xFF2C3A8C);

/// Formats an amount in Pakistani Rupees, e.g. `Rs. 12,500` or `Rs. 12,500.50`.
String formatPkr(double amount) {
  final bool isNegative = amount < 0;
  final double safeAmount = amount.isFinite ? amount.abs() : 0;
  final List<String> parts = safeAmount.toStringAsFixed(2).split('.');
  final String whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (Match _) => ',',
  );
  final bool hasFraction = parts.last != '00';
  final String formatted = hasFraction ? '$whole.${parts.last}' : whole;
  return '${isNegative ? '-' : ''}Rs. $formatted';
}

String _formatDate(DateTime dateTime) {
  const List<String> months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final DateTime local = dateTime.toLocal();
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

// ---------------------------------------------------------------------------
// Domain model and local persistence
// ---------------------------------------------------------------------------

enum TransactionType { expense, receivable, payable }

extension TransactionTypeDetails on TransactionType {
  bool get isExpense => this == TransactionType.expense;

  bool get isReceivable => this == TransactionType.receivable;

  /// Label shown on transaction cards and in the summary.
  String get displayLabel => switch (this) {
    TransactionType.expense => 'Expense',
    TransactionType.receivable => 'Receivable',
    TransactionType.payable => 'Payable',
  };

  /// Full label used by the type selector and accessibility services.
  String get fullLabel => switch (this) {
    TransactionType.expense => 'Expense',
    TransactionType.receivable => 'Lent / Receivable',
    TransactionType.payable => 'Borrowed / Payable',
  };

  String get optionTitle => switch (this) {
    TransactionType.expense => 'Expense',
    TransactionType.receivable => 'Lent',
    TransactionType.payable => 'Borrowed',
  };

  String get optionCaption => switch (this) {
    TransactionType.expense => 'Spending',
    TransactionType.receivable => 'Receivable',
    TransactionType.payable => 'Payable',
  };

  IconData get cardIcon => switch (this) {
    TransactionType.expense => Icons.shopping_bag_outlined,
    TransactionType.receivable => Icons.call_received_rounded,
    TransactionType.payable => Icons.call_made_rounded,
  };

  IconData get optionIcon => switch (this) {
    TransactionType.expense => Icons.shopping_bag_outlined,
    TransactionType.receivable => Icons.south_west_rounded,
    TransactionType.payable => Icons.north_east_rounded,
  };

  String get emptyTitle => switch (this) {
    TransactionType.expense => 'No expenses yet',
    TransactionType.receivable => 'No debts recorded',
    TransactionType.payable => 'No debts recorded',
  };
}

enum LedgerTab { expenses, debts }

@immutable
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.type,
    required this.title,
    required this.amount,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final TransactionType type;
  final String title;
  final double amount;
  final String note;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'type': type.name,
    'title': title,
    'amount': amount,
    'note': note,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory LedgerEntry.fromJson(Map<String, dynamic> json) {
    final Object? rawId = json['id'];
    final Object? rawTitle = json['title'];
    final Object? rawType = json['type'];
    final Object? rawAmount = json['amount'];
    final Object? rawNote = json['note'];
    final Object? rawCreatedAt = json['createdAt'];

    if (rawId is! String || rawId.trim().isEmpty) {
      throw const FormatException('Entry id is missing.');
    }
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      throw const FormatException('Entry title is missing.');
    }

    TransactionType? type;
    for (final TransactionType candidate in TransactionType.values) {
      if (candidate.name == rawType) {
        type = candidate;
        break;
      }
    }
    if (type == null) {
      throw const FormatException('Unknown transaction type.');
    }

    final double? amount = switch (rawAmount) {
      final num value => value.toDouble(),
      final String value => double.tryParse(value),
      _ => null,
    };
    if (amount == null || !amount.isFinite || amount <= 0) {
      throw const FormatException('Invalid amount.');
    }

    if (rawCreatedAt is! String) {
      throw const FormatException('Entry date is missing.');
    }
    final DateTime? createdAt = DateTime.tryParse(rawCreatedAt);
    if (createdAt == null) {
      throw const FormatException('Invalid entry date.');
    }

    return LedgerEntry(
      id: rawId,
      type: type,
      title: rawTitle.trim(),
      amount: amount,
      note: rawNote is String ? rawNote.trim() : '',
      createdAt: createdAt,
    );
  }
}

@immutable
class TransactionDraft {
  const TransactionDraft({
    required this.type,
    required this.title,
    required this.amount,
    required this.note,
  });

  final TransactionType type;
  final String title;
  final double amount;
  final String note;
}

/// Decodes a JSON array of transactions. Malformed entries are skipped so one
/// bad record can never break the whole ledger.
List<LedgerEntry> decodeLedgerEntries(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return <LedgerEntry>[];
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return <LedgerEntry>[];
  }

  if (decoded is! List<dynamic>) {
    return <LedgerEntry>[];
  }

  final List<LedgerEntry> entries = <LedgerEntry>[];
  final Set<String> seenIds = <String>{};
  for (final Object? item in decoded) {
    if (item is! Map<dynamic, dynamic>) {
      continue;
    }
    try {
      final LedgerEntry entry = LedgerEntry.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (seenIds.add(entry.id)) {
        entries.add(entry);
      }
    } catch (_) {
      // Skip invalid records and keep the valid ones.
    }
  }
  return entries;
}

abstract interface class LedgerStorage {
  Future<List<LedgerEntry>> load();

  Future<void> save(List<LedgerEntry> entries);
}

/// Persists transactions as a JSON array in `shared_preferences`.
class SharedPreferencesLedgerStorage implements LedgerStorage {
  SharedPreferencesLedgerStorage({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  static const String storageKey = 'expense_ledger.transactions.v1';

  final SharedPreferencesAsync _preferences;

  @override
  Future<List<LedgerEntry>> load() async {
    final String? raw = await _preferences.getString(storageKey);
    return decodeLedgerEntries(raw);
  }

  @override
  Future<void> save(List<LedgerEntry> entries) {
    final String encoded = jsonEncode(
      entries
          .map((LedgerEntry entry) => entry.toJson())
          .toList(growable: false),
    );
    return _preferences.setString(storageKey, encoded);
  }
}

// ---------------------------------------------------------------------------
// App root and Material 3 theme
// ---------------------------------------------------------------------------

class ExpenseLedgerApp extends StatelessWidget {
  const ExpenseLedgerApp({super.key, this.storage});

  /// Optional storage override, primarily useful for tests.
  final LedgerStorage? storage;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Expense Ledger',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: SplashScreen(storage: storage),
    );
  }
}

/// Animated launch screen shown for five seconds before the ledger opens.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.storage,
    this.duration = const Duration(seconds: 5),
  });

  /// Storage handed to the home screen once the splash finishes.
  final LedgerStorage? storage;

  /// How long the splash stays visible before navigating to the ledger.
  final Duration duration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final CurvedAnimation _badgeScaleCurve;
  late final CurvedAnimation _badgeOpacityCurve;
  late final CurvedAnimation _titleOpacityCurve;
  late final CurvedAnimation _titleSlideCurve;
  late final CurvedAnimation _loaderOpacityCurve;
  late final Animation<double> _badgeScale;
  late final Animation<Offset> _titleSlide;
  Timer? _navigationTimer;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _badgeScaleCurve = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0, 0.55, curve: Curves.easeOutBack),
    );
    _badgeOpacityCurve = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0, 0.3, curve: Curves.easeOut),
    );
    _titleOpacityCurve = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.28, 0.72, curve: Curves.easeOut),
    );
    _titleSlideCurve = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.28, 0.8, curve: Curves.easeOutCubic),
    );
    _loaderOpacityCurve = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.55, 1, curve: Curves.easeOut),
    );
    _badgeScale = Tween<double>(begin: 0.72, end: 1).animate(_badgeScaleCurve);
    _titleSlide = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(_titleSlideCurve);
    _entranceController.forward();
    _navigationTimer = Timer(widget.duration, _openLedger);
  }

  void _openLedger() {
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushReplacement<void, void>(
      PageRouteBuilder<void>(
        settings: const RouteSettings(name: '/ledger'),
        transitionDuration: const Duration(milliseconds: 520),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => LedgerHomePage(storage: widget.storage),
        transitionsBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
              Widget child,
            ) {
              final Animation<double> curved = animation.drive(
                CurveTween(curve: Curves.easeOutCubic),
              );
              return FadeTransition(
                opacity: curved,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.97, end: 1).animate(curved),
                  child: child,
                ),
              );
            },
      ),
    );
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    _badgeScaleCurve.dispose();
    _badgeOpacityCurve.dispose();
    _titleOpacityCurve.dispose();
    _titleSlideCurve.dispose();
    _loaderOpacityCurve.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        key: const Key('splash-screen'),
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF00909E), _brandTeal, _brandIndigo],
              stops: <double>[0, 0.42, 1],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.55, -0.6),
                    radius: 1.2,
                    colors: <Color>[
                      Colors.white.withValues(alpha: 0.13),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
              const Positioned(
                top: -110,
                right: -80,
                child: _GlowCircle(size: 320, opacity: 0.07),
              ),
              const Positioned(
                bottom: -140,
                left: -100,
                child: _GlowCircle(size: 360, opacity: 0.06),
              ),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FadeTransition(
                          opacity: _badgeOpacityCurve,
                          child: ScaleTransition(
                            scale: _badgeScale,
                            child: const _SplashBadge(),
                          ),
                        ),
                        const SizedBox(height: 28),
                        FadeTransition(
                          opacity: _titleOpacityCurve,
                          child: SlideTransition(
                            position: _titleSlide,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  'Expense Ledger',
                                  key: const Key('splash-title'),
                                  textAlign: TextAlign.center,
                                  style: textTheme.displaySmall?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.8,
                                    height: 1.1,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Track expenses. Settle debts.',
                                  textAlign: TextAlign.center,
                                  style: textTheme.bodyLarge?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 46),
                        FadeTransition(
                          opacity: _loaderOpacityCurve,
                          child: SizedBox(
                            key: const Key('splash-loader'),
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6,
                              color: Colors.white.withValues(alpha: 0.95),
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.2,
                              ),
                              semanticsLabel: 'Loading Expense Ledger',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SplashBadge extends StatelessWidget {
  const _SplashBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('splash-badge'),
      width: 176,
      height: 176,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Container(
        width: 132,
        height: 132,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Colors.white.withValues(alpha: 0.3),
              Colors.white.withValues(alpha: 0.08),
            ],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.38),
            width: 1.5,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: const Color(0xFF0A1550).withValues(alpha: 0.35),
              blurRadius: 34,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: const Icon(
          Icons.account_balance_wallet_rounded,
          color: Colors.white,
          size: 64,
          semanticLabel: 'Wallet',
        ),
      ),
    );
  }
}

ColorScheme _buildColorScheme(Brightness brightness) {
  final bool isDark = brightness == Brightness.dark;
  return ColorScheme.fromSeed(
    seedColor: _brandTeal,
    brightness: brightness,
    primary: isDark ? const Color(0xFF7FD9E0) : _brandTeal,
    onPrimary: isDark ? const Color(0xFF00363B) : Colors.white,
    secondary: isDark ? const Color(0xFFB9C3FF) : const Color(0xFF3F51B5),
    onSecondary: isDark ? const Color(0xFF17257A) : Colors.white,
    secondaryContainer: isDark
        ? const Color(0xFF34439E)
        : const Color(0xFFDFE1FF),
    onSecondaryContainer: isDark
        ? const Color(0xFFDDE1FF)
        : const Color(0xFF0B1B75),
  );
}

ThemeData _buildTheme(Brightness brightness) {
  final bool isDark = brightness == Brightness.dark;
  final ColorScheme scheme = _buildColorScheme(brightness);
  final ThemeData base = ThemeData(colorScheme: scheme);
  final TextTheme textTheme = base.textTheme;

  final Color background = isDark
      ? scheme.surfaceContainerLowest
      : scheme.surfaceContainerLow;
  final Color cardColor = isDark
      ? scheme.surfaceContainerLow
      : scheme.surfaceContainerLowest;
  final Color fieldFill = isDark
      ? scheme.surfaceContainerHigh
      : scheme.surfaceContainerLow;
  final Color borderColor = scheme.outlineVariant.withValues(
    alpha: isDark ? 0.55 : 0.8,
  );
  final Color hintColor = scheme.onSurfaceVariant.withValues(alpha: 0.72);

  OutlineInputBorder outlineBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  return base.copyWith(
    scaffoldBackgroundColor: background,
    appBarTheme: AppBarThemeData(
      backgroundColor: background,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 20,
      toolbarHeight: 68,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
      ),
    ),
    cardTheme: CardThemeData(
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: borderColor),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: outlineBorder(borderColor),
      enabledBorder: outlineBorder(borderColor),
      focusedBorder: outlineBorder(scheme.primary, width: 1.8),
      errorBorder: outlineBorder(scheme.error),
      focusedErrorBorder: outlineBorder(scheme.error, width: 1.8),
      labelStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: TextStyle(
        color: scheme.primary,
        fontWeight: FontWeight.w700,
      ),
      hintStyle: TextStyle(color: hintColor, fontWeight: FontWeight.w400),
      prefixStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
      ),
      prefixIconColor: scheme.onSurfaceVariant,
      errorStyle: TextStyle(color: scheme.error, fontWeight: FontWeight.w500),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.1,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      focusElevation: 3,
      hoverElevation: 4,
      shape: const CircleBorder(),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 48)),
        padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
          EdgeInsets.symmetric(horizontal: 12),
        ),
        backgroundColor: WidgetStateProperty.resolveWith<Color>((
          Set<WidgetState> states,
        ) {
          return states.contains(WidgetState.selected)
              ? scheme.primary
              : cardColor;
        }),
        foregroundColor: WidgetStateProperty.resolveWith<Color>((
          Set<WidgetState> states,
        ) {
          return states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurfaceVariant;
        }),
        side: WidgetStatePropertyAll<BorderSide>(
          BorderSide(color: borderColor),
        ),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        textStyle: const WidgetStatePropertyAll<TextStyle>(
          TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 4,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: isDark
          ? const Color(0xFFE3E9E9)
          : const Color(0xFF1E2A2B),
      contentTextStyle: TextStyle(
        color: isDark ? const Color(0xFF1E2A2B) : Colors.white,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: isDark ? _brandTeal : const Color(0xFF8FE3EC),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cardColor,
      modalBackgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: scheme.outlineVariant,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.6),
    ),
  );
}

// ---------------------------------------------------------------------------
// Home page
// ---------------------------------------------------------------------------

class LedgerHomePage extends StatefulWidget {
  const LedgerHomePage({super.key, this.storage});

  final LedgerStorage? storage;

  @override
  State<LedgerHomePage> createState() => _LedgerHomePageState();
}

class _LedgerHomePageState extends State<LedgerHomePage> {
  late final LedgerStorage _storage;
  final ScrollController _scrollController = ScrollController();

  List<LedgerEntry> _entries = <LedgerEntry>[];
  LedgerTab _selectedTab = LedgerTab.expenses;
  bool _isLoading = true;
  bool _loadFailed = false;
  int _idSequence = 0;
  Future<void> _saveQueue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? SharedPreferencesLedgerStorage();
    unawaited(_fetchEntries());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  static int _newestFirst(LedgerEntry a, LedgerEntry b) {
    return b.createdAt.compareTo(a.createdAt);
  }

  Future<void> _fetchEntries() async {
    try {
      final List<LedgerEntry> loaded = await _storage.load();
      if (!mounted) {
        return;
      }
      final Set<String> seenIds = <String>{};
      final List<LedgerEntry> sorted =
          loaded.where((LedgerEntry entry) => seenIds.add(entry.id)).toList()
            ..sort(_newestFirst);
      setState(() {
        _entries = sorted;
        _isLoading = false;
        _loadFailed = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _retryLoad() async {
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });
    await _fetchEntries();
  }

  /// Queues writes so rapid changes are persisted in order and never overwrite
  /// a newer snapshot with an older one.
  void _persist() {
    final List<LedgerEntry> snapshot = List<LedgerEntry>.unmodifiable(_entries);
    _saveQueue = _saveQueue.then((_) async {
      try {
        await _storage.save(snapshot);
      } catch (_) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Couldn't save changes. Please try again."),
          ),
        );
      }
    });
  }

  String _generateId(DateTime now) {
    String id;
    do {
      id = '${now.microsecondsSinceEpoch}-${_idSequence++}';
    } while (_entries.any((LedgerEntry entry) => entry.id == id));
    return id;
  }

  void _selectTab(LedgerTab tab) {
    if (_selectedTab == tab) {
      return;
    }
    setState(() => _selectedTab = tab);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _openAddSheet() async {
    if (_isLoading || _loadFailed) {
      return;
    }

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final TransactionType initialType = _selectedTab == LedgerTab.expenses
        ? TransactionType.expense
        : TransactionType.receivable;

    final TransactionDraft? draft =
        await showModalBottomSheet<TransactionDraft>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          constraints: const BoxConstraints(maxWidth: 560),
          builder: (BuildContext context) {
            return _AddTransactionSheet(initialType: initialType);
          },
        );

    if (draft == null || !mounted) {
      return;
    }

    final DateTime now = DateTime.now().toUtc();
    final LedgerEntry entry = LedgerEntry(
      id: _generateId(now),
      type: draft.type,
      title: draft.title,
      amount: draft.amount,
      note: draft.note,
      createdAt: now,
    );

    setState(() {
      _entries = <LedgerEntry>[entry, ..._entries]..sort(_newestFirst);
      _selectedTab = draft.type.isExpense
          ? LedgerTab.expenses
          : LedgerTab.debts;
    });
    _persist();
  }

  void _removeEntry(LedgerEntry entry) {
    final int index = _entries.indexWhere(
      (LedgerEntry item) => item.id == entry.id,
    );
    if (index < 0) {
      return;
    }

    setState(() => _entries.removeAt(index));
    _persist();

    final String message = switch (entry.type) {
      TransactionType.expense => 'Expense removed',
      TransactionType.receivable => 'Receivable marked as received',
      TransactionType.payable => 'Payable marked as paid',
    };

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _restoreEntry(entry),
        ),
      ),
    );
  }

  void _restoreEntry(LedgerEntry entry) {
    if (!mounted || _entries.any((LedgerEntry item) => item.id == entry.id)) {
      return;
    }
    setState(() {
      _entries = <LedgerEntry>[..._entries, entry]..sort(_newestFirst);
    });
    _persist();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: <Widget>[
            _BrandMark(),
            SizedBox(width: 11),
            Flexible(
              child: Text(
                'Expense Ledger',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: _isLoading || _loadFailed
          ? null
          : FloatingActionButton(
              key: const Key('add-fab'),
              tooltip: 'Add transaction',
              onPressed: _openAddSheet,
              child: const Icon(Icons.add_rounded, size: 28),
            ),
      body: SafeArea(top: false, child: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return const _LoadingView();
    }
    if (_loadFailed) {
      return _LoadErrorView(onRetry: _retryLoad);
    }

    final List<LedgerEntry> expenses = <LedgerEntry>[];
    final List<LedgerEntry> debts = <LedgerEntry>[];
    double totalExpenses = 0;
    double totalReceivable = 0;
    double totalPayable = 0;

    for (final LedgerEntry entry in _entries) {
      switch (entry.type) {
        case TransactionType.expense:
          expenses.add(entry);
          totalExpenses += entry.amount;
        case TransactionType.receivable:
          debts.add(entry);
          totalReceivable += entry.amount;
        case TransactionType.payable:
          debts.add(entry);
          totalPayable += entry.amount;
      }
    }

    final bool showingExpenses = _selectedTab == LedgerTab.expenses;
    final List<LedgerEntry> visible = showingExpenses ? expenses : debts;

    return CustomScrollView(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverToBoxAdapter(
            child: _SummaryCard(
              totalExpenses: totalExpenses,
              totalReceivable: totalReceivable,
              totalPayable: totalPayable,
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverToBoxAdapter(
            child: SegmentedButton<LedgerTab>(
              key: const Key('ledger-tabs'),
              segments: const <ButtonSegment<LedgerTab>>[
                ButtonSegment<LedgerTab>(
                  value: LedgerTab.expenses,
                  label: Text('Expenses'),
                ),
                ButtonSegment<LedgerTab>(
                  value: LedgerTab.debts,
                  label: Text('Debts'),
                ),
              ],
              selected: <LedgerTab>{_selectedTab},
              onSelectionChanged: (Set<LedgerTab> selection) {
                if (selection.isNotEmpty) {
                  _selectTab(selection.first);
                }
              },
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 20, 16, 12),
          sliver: SliverToBoxAdapter(
            child: _SectionHeader(
              title: showingExpenses ? 'Recent expenses' : 'Debt records',
              count: visible.length,
            ),
          ),
        ),
        if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyState(tab: _selectedTab, onAdd: _openAddSheet),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
            sliver: SliverList.separated(
              itemCount: visible.length,
              separatorBuilder: (BuildContext context, int index) =>
                  const SizedBox(height: 10),
              itemBuilder: (BuildContext context, int index) {
                final LedgerEntry entry = visible[index];
                return _SwipeableEntryCard(
                  key: ValueKey<String>(entry.id),
                  entry: entry,
                  onAction: () => _removeEntry(entry),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[_brandTeal, _brandIndigo],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: _brandIndigo.withValues(alpha: 0.22),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: const Icon(
        Icons.account_balance_wallet_rounded,
        color: Colors.white,
        size: 20,
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
            width: 34,
            height: 34,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              semanticsLabel: 'Loading transactions',
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Loading your ledger...',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadErrorView extends StatelessWidget {
  const _LoadErrorView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.cloud_off_rounded,
                size: 36,
                color: scheme.onErrorContainer,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              "Couldn't load your ledger",
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'We could not read your saved transactions. Please try again.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),
            FilledButton.tonalIcon(
              key: const Key('retry-load-button'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dashboard summary and shared color helpers
// ---------------------------------------------------------------------------

({Color accent, Color container}) _typeColors(
  BuildContext context,
  TransactionType type,
) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  if (type == TransactionType.receivable) {
    final bool isDark = scheme.brightness == Brightness.dark;
    return (
      accent: isDark ? const Color(0xFF7ADFA5) : const Color(0xFF0F7A4A),
      container: isDark ? const Color(0xFF123D2A) : const Color(0xFFD9F5E5),
    );
  }
  return (accent: scheme.error, container: scheme.errorContainer);
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.totalExpenses,
    required this.totalReceivable,
    required this.totalPayable,
  });

  final double totalExpenses;
  final double totalReceivable;
  final double totalPayable;

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final Color subtleWhite = Colors.white.withValues(alpha: 0.86);

    return Container(
      key: const Key('summary-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[_brandTeal, _brandIndigo],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: _brandIndigo.withValues(alpha: 0.25),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: <Widget>[
          const Positioned(
            top: -48,
            right: -38,
            child: _GlowCircle(size: 158, opacity: 0.08),
          ),
          const Positioned(
            bottom: -66,
            left: -30,
            child: _GlowCircle(size: 156, opacity: 0.06),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.insights_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Overview',
                        style: textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Text(
                        'PKR',
                        style: textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Total Expenses',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelLarge?.copyWith(
                    color: subtleWhite,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.1,
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      formatPkr(totalExpenses),
                      key: const Key('total-expenses-value'),
                      maxLines: 1,
                      style: textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.8,
                        height: 1.15,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Colors.white.withValues(alpha: 0.14),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: _DebtMetric(
                        label: 'Receivable',
                        helper: 'Money to receive',
                        value: formatPkr(totalReceivable),
                        valueKey: const Key('receivable-value'),
                        valueColor: const Color(0xFFB9F6CA),
                        dotColor: const Color(0xFF69F0AE),
                        subtleWhite: subtleWhite,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 58,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                    Expanded(
                      child: _DebtMetric(
                        label: 'Payable',
                        helper: 'Money to pay',
                        value: formatPkr(totalPayable),
                        valueKey: const Key('payable-value'),
                        valueColor: const Color(0xFFFFCDD2),
                        dotColor: const Color(0xFFFF8A80),
                        subtleWhite: subtleWhite,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DebtMetric extends StatelessWidget {
  const _DebtMetric({
    required this.label,
    required this.helper,
    required this.value,
    required this.valueKey,
    required this.valueColor,
    required this.dotColor,
    required this.subtleWhite,
  });

  final String label;
  final String helper;
  final String value;
  final Key valueKey;
  final Color valueColor;
  final Color dotColor;
  final Color subtleWhite;

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  color: subtleWhite,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        SizedBox(
          width: double.infinity,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              key: valueKey,
              maxLines: 1,
              style: textTheme.titleLarge?.copyWith(
                color: valueColor,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                height: 1.15,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          helper,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: Colors.white.withValues(alpha: 0.84),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _GlowCircle extends StatelessWidget {
  const _GlowCircle({required this.size, required this.opacity});

  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: opacity),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Section header and empty state
// ---------------------------------------------------------------------------

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: scheme.secondaryContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '$count ${count == 1 ? 'entry' : 'entries'}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSecondaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.tab, required this.onAdd});

  final LedgerTab tab;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool isExpenses = tab == LedgerTab.expenses;

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 12, 32, 112),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: isExpenses
                    ? scheme.primaryContainer
                    : scheme.secondaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isExpenses
                    ? Icons.receipt_long_rounded
                    : Icons.handshake_outlined,
                size: 38,
                color: isExpenses
                    ? scheme.onPrimaryContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              isExpenses ? 'No expenses yet' : 'No debts recorded',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isExpenses
                  ? 'Track your daily spending here. Tap the + button or add your first expense below.'
                  : 'Money you lend or borrow will show up here. Tap the + button or add your first debt below.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              key: const Key('empty-add-button'),
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded),
              label: Text(isExpenses ? 'Add expense' : 'Add debt'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Transaction cards
// ---------------------------------------------------------------------------

class _SwipeableEntryCard extends StatelessWidget {
  const _SwipeableEntryCard({
    super.key,
    required this.entry,
    required this.onAction,
  });

  final LedgerEntry entry;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey<String>('dismiss-${entry.id}'),
      direction: DismissDirection.endToStart,
      dismissThresholds: const <DismissDirection, double>{
        DismissDirection.endToStart: 0.35,
      },
      onDismissed: (DismissDirection direction) => onAction(),
      // Only end-to-start swipes are enabled, so the single background is
      // revealed from the trailing edge.
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 22),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.delete_outline_rounded,
              color: scheme.onErrorContainer,
              size: 21,
            ),
            const SizedBox(width: 6),
            Text(
              'Delete',
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      child: _EntryCard(entry: entry, onAction: onAction),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.onAction});

  final LedgerEntry entry;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final bool isDark = scheme.brightness == Brightness.dark;
    final ({Color accent, Color container}) colors = _typeColors(
      context,
      entry.type,
    );

    final String actionTooltip = switch (entry.type) {
      TransactionType.expense => 'Delete expense',
      TransactionType.receivable => 'Mark as received',
      TransactionType.payable => 'Mark as paid',
    };
    final IconData actionIcon = entry.type.isExpense
        ? Icons.delete_outline_rounded
        : Icons.check_rounded;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: colors.container,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(entry.type.cardIcon, color: colors.accent, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formatPkr(entry.amount),
                        key: ValueKey<String>('amount-${entry.id}'),
                        maxLines: 1,
                        style: textTheme.titleMedium?.copyWith(
                          color: colors.accent,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_formatDate(entry.createdAt)} · ${entry.type.displayLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (entry.note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? scheme.surfaceContainerHigh.withValues(alpha: 0.7)
                            : scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        entry.note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 2),
            IconButton(
              key: ValueKey<String>('action-${entry.id}'),
              tooltip: actionTooltip,
              onPressed: onAction,
              icon: Icon(actionIcon, size: 21),
              style: IconButton.styleFrom(
                foregroundColor: colors.accent,
                backgroundColor: colors.container,
                minimumSize: const Size(40, 40),
                padding: EdgeInsets.zero,
                shape: const CircleBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Add transaction bottom sheet
// ---------------------------------------------------------------------------

class _AddTransactionSheet extends StatefulWidget {
  const _AddTransactionSheet({required this.initialType});

  final TransactionType initialType;

  @override
  State<_AddTransactionSheet> createState() => _AddTransactionSheetState();
}

class _AddTransactionSheetState extends State<_AddTransactionSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  late TransactionType _type = widget.initialType;
  AutovalidateMode _autovalidateMode = AutovalidateMode.disabled;

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String get _titleHint => switch (_type) {
    TransactionType.expense => 'e.g. Groceries',
    TransactionType.receivable => 'e.g. Ahmed (friend)',
    TransactionType.payable => 'e.g. Bank or Sara',
  };

  String? _validateAmount(String? value) {
    final String raw = value?.trim() ?? '';
    if (raw.isEmpty) {
      return 'Enter an amount';
    }
    final double? amount = double.tryParse(raw);
    if (amount == null || !amount.isFinite) {
      return 'Enter a valid amount';
    }
    if (amount <= 0) {
      return 'Enter an amount greater than 0';
    }
    return null;
  }

  void _selectType(TransactionType type) {
    if (_type == type) {
      return;
    }
    setState(() => _type = type);
  }

  void _submit() {
    final FormState? form = _formKey.currentState;
    if (form == null) {
      return;
    }
    if (!form.validate()) {
      if (_autovalidateMode != AutovalidateMode.onUserInteraction) {
        setState(() => _autovalidateMode = AutovalidateMode.onUserInteraction);
      }
      return;
    }

    final double amount = double.parse(_amountController.text.trim());
    Navigator.of(context).pop(
      TransactionDraft(
        type: _type,
        title: _titleController.text.trim(),
        amount: amount,
        note: _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final double keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Form(
            key: _formKey,
            autovalidateMode: _autovalidateMode,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Add transaction',
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Choose a type and fill in the details.',
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.surfaceContainerHigh.withValues(
                          alpha: scheme.brightness == Brightness.dark
                              ? 0.55
                              : 0.65,
                        ),
                        foregroundColor: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Transaction type',
                  style: textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.1,
                  ),
                ),
                const SizedBox(height: 8),
                _TypeSelector(selected: _type, onChanged: _selectType),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('title-field'),
                  controller: _titleController,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  maxLength: 60,
                  inputFormatters: <TextInputFormatter>[
                    LengthLimitingTextInputFormatter(60),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Title or person name',
                    hintText: _titleHint,
                    prefixIcon: const Icon(Icons.edit_note_rounded),
                    counterText: '',
                  ),
                  validator: (String? value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a title or name';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('amount-field'),
                  controller: _amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.next,
                  inputFormatters: <TextInputFormatter>[
                    const _AmountInputFormatter(),
                  ],
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount',
                    hintText: '0.00',
                    prefixText: 'Rs.  ',
                    prefixIcon: Icon(Icons.payments_outlined),
                  ),
                  validator: _validateAmount,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('note-field'),
                  controller: _noteController,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  minLines: 2,
                  maxLines: 3,
                  maxLength: 120,
                  inputFormatters: <TextInputFormatter>[
                    LengthLimitingTextInputFormatter(120),
                  ],
                  onFieldSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'Add a short note',
                    alignLabelWithHint: true,
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('save-transaction-button'),
                    onPressed: _submit,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Save'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypeSelector extends StatelessWidget {
  const _TypeSelector({required this.selected, required this.onChanged});

  final TransactionType selected;
  final ValueChanged<TransactionType> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scaledLabelSize = MediaQuery.textScalerOf(context)
            .scale(14);
        // Three side-by-side options need enough width and a moderate text
        // scale for their titles/captions; otherwise stack them vertically.
        final bool useVerticalLayout =
            constraints.maxWidth < 288 || scaledLabelSize > 16.8;

        if (useVerticalLayout) {
          return Column(
            children: <Widget>[
              for (final TransactionType type
                  in TransactionType.values) ...<Widget>[
                _TypeOption(
                  type: type,
                  selected: type == selected,
                  compact: true,
                  onTap: () => onChanged(type),
                ),
                if (type != TransactionType.values.last)
                  const SizedBox(height: 8),
              ],
            ],
          );
        }

        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final TransactionType type
                  in TransactionType.values) ...<Widget>[
                Expanded(
                  child: _TypeOption(
                    type: type,
                    selected: type == selected,
                    compact: false,
                    onTap: () => onChanged(type),
                  ),
                ),
                if (type != TransactionType.values.last)
                  const SizedBox(width: 8),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _TypeOption extends StatelessWidget {
  const _TypeOption({
    required this.type,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final TransactionType type;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final bool isDark = scheme.brightness == Brightness.dark;
    final ({Color accent, Color container}) colors = _typeColors(context, type);
    final BorderRadius radius = BorderRadius.circular(16);

    final Color background = selected
        ? colors.container
        : (isDark
              ? scheme.surfaceContainerHigh.withValues(alpha: 0.55)
              : scheme.surfaceContainerLow);
    final Color borderColor = selected
        ? colors.accent
        : scheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.8);
    final Color labelColor = scheme.onSurface;
    final Color captionColor = selected
        ? colors.accent
        : scheme.onSurfaceVariant;

    final Widget iconBadge = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? colors.accent.withValues(alpha: isDark ? 0.18 : 0.14)
            : scheme.surfaceContainerHighest.withValues(
                alpha: isDark ? 0.45 : 0.7,
              ),
      ),
      child: Icon(
        type.optionIcon,
        size: 19,
        color: selected ? colors.accent : scheme.onSurfaceVariant,
      ),
    );

    final Widget content;
    if (compact) {
      content = Row(
        children: <Widget>[
          iconBadge,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  type.optionTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelLarge?.copyWith(
                    color: labelColor,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  type.optionCaption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: captionColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            selected ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 20,
            color: selected ? colors.accent : scheme.outline,
          ),
        ],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          iconBadge,
          const SizedBox(height: 7),
          Text(
            type.optionTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelLarge?.copyWith(
              color: labelColor,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            type.optionCaption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelSmall?.copyWith(
              color: captionColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    return Semantics(
      button: true,
      selected: selected,
      label: type.fullLabel,
      excludeSemantics: true,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: borderColor, width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: <Widget>[
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 12 : 8,
                  vertical: compact ? 12 : 10,
                ),
                child: compact
                    ? content
                    : SizedBox(width: double.infinity, child: content),
              ),
              if (selected && !compact)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: colors.accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Restricts amount input to up to 9 whole digits and 2 decimal places.
class _AmountInputFormatter extends TextInputFormatter {
  const _AmountInputFormatter();

  static final RegExp _pattern = RegExp(r'^\d{0,9}(\.\d{0,2})?$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty || _pattern.hasMatch(newValue.text)) {
      return newValue;
    }
    return oldValue;
  }
}
