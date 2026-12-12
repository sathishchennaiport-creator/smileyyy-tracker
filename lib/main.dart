import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmileyyyTrackerApp());
}

// ==========================================
// 1. DATA MODELS
// ==========================================
class TrackRecord {
  final int? id;
  final String number;
  final String country;
  final String isdCode;
  final String region;
  final String carrier;
  final String lineType;
  final String coordinates;
  final String tag;
  final String note;
  final String searchedAt;

  const TrackRecord({
    this.id,
    required this.number,
    required this.country,
    required this.isdCode,
    required this.region,
    required this.carrier,
    required this.lineType,
    required this.coordinates,
    this.tag = 'Unknown',
    this.note = '',
    required this.searchedAt,
  });

  TrackRecord copyWith({
    int? id,
    String? country,
    String? region,
    String? carrier,
    String? lineType,
    String? tag,
    String? note,
  }) {
    return TrackRecord(
      id: id ?? this.id,
      number: number,
      country: country ?? this.country,
      isdCode: isdCode,
      region: region ?? this.region,
      carrier: carrier ?? this.carrier,
      lineType: lineType ?? this.lineType,
      coordinates: coordinates,
      tag: tag ?? this.tag,
      note: note ?? this.note,
      searchedAt: searchedAt,
    );
  }
}

class PlaceInfo {
  final String name;
  final String coords;
  final String carrier;

  const PlaceInfo(this.name, this.coords, [this.carrier = '']);
}

class CodeItem {
  final String code;
  final String place;
  final String category;

  const CodeItem(this.code, this.place, this.category);
}

String nowTimestamp() {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(now.day)}-${two(now.month)}-${now.year} ${two(now.hour)}:${two(now.minute)}';
}

// ==========================================
// 2. LOCAL SQLITE DATABASE
// ==========================================
class TrackerDB {
  static Database? _db;

  static Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, 'smileyyy_tracker_v1.db');
    _db = await openDatabase(
      fullPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            number TEXT,
            country TEXT,
            isd_code TEXT,
            region TEXT,
            carrier TEXT,
            line_type TEXT,
            coordinates TEXT,
            tag TEXT,
            note TEXT,
            searched_at TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE settings (
            setting_key TEXT PRIMARY KEY,
            setting_value TEXT
          )
        ''');
      },
    );
    return _db!;
  }

  static Future<int> saveRecord(TrackRecord rec) async {
    final db = await database;
    return db.insert('history', {
      'number': rec.number,
      'country': rec.country,
      'isd_code': rec.isdCode,
      'region': rec.region,
      'carrier': rec.carrier,
      'line_type': rec.lineType,
      'coordinates': rec.coordinates,
      'tag': rec.tag,
      'note': rec.note,
      'searched_at': rec.searchedAt,
    });
  }

  static Future<List<TrackRecord>> getHistory() async {
    final db = await database;
    final rows = await db.query('history', orderBy: 'id DESC');
    final results = <TrackRecord>[];
    for (final row in rows) {
      results.add(
        TrackRecord(
          id: row['id'] as int?,
          number: (row['number'] ?? '').toString(),
          country: (row['country'] ?? '').toString(),
          isdCode: (row['isd_code'] ?? '').toString(),
          region: (row['region'] ?? '').toString(),
          carrier: (row['carrier'] ?? '').toString(),
          lineType: (row['line_type'] ?? '').toString(),
          coordinates: (row['coordinates'] ?? '').toString(),
          tag: (row['tag'] ?? 'Unknown').toString(),
          note: (row['note'] ?? '').toString(),
          searchedAt: (row['searched_at'] ?? '').toString(),
        ),
      );
    }
    return results;
  }

  static Future<void> updateTagAndNote(int id, String tag, String note) async {
    final db = await database;
    await db.update(
      'history',
      {'tag': tag, 'note': note},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> deleteRecord(int id) async {
    final db = await database;
    await db.delete('history', where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> clearHistory() async {
    final db = await database;
    await db.delete('history');
  }

  static Future<String> getApiKey() async {
    final db = await database;
    final rows = await db.query(
      'settings',
      where: 'setting_key = ?',
      whereArgs: ['numverify_key'],
    );
    if (rows.isEmpty) return '';
    return (rows.first['setting_value'] ?? '').toString();
  }

  static Future<void> saveApiKey(String key) async {
    final db = await database;
    await db.insert(
      'settings',
      {'setting_key': 'numverify_key', 'setting_value': key.trim()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

// ==========================================
// 3. OFFLINE + OPTIONAL API NUMBER ANALYZER
// ==========================================
class NumberAnalyzer {
  static const Map<String, PlaceInfo> countryTable = {
    '971': PlaceInfo('United Arab Emirates', '25.2048, 55.2708'),
    '966': PlaceInfo('Saudi Arabia', '24.7136, 46.6753'),
    '974': PlaceInfo('Qatar', '25.2854, 51.5310'),
    '965': PlaceInfo('Kuwait', '29.3759, 47.9774'),
    '968': PlaceInfo('Oman', '23.5880, 58.3829'),
    '973': PlaceInfo('Bahrain', '26.2285, 50.5860'),
    '880': PlaceInfo('Bangladesh', '23.8103, 90.4125'),
    '977': PlaceInfo('Nepal', '27.7172, 85.3240'),
    '353': PlaceInfo('Ireland', '53.3498, -6.2603'),
    '91': PlaceInfo('India', '20.5937, 78.9629'),
    '94': PlaceInfo('Sri Lanka', '6.9271, 79.8612'),
    '92': PlaceInfo('Pakistan', '33.6844, 73.0479'),
    '65': PlaceInfo('Singapore', '1.3521, 103.8198'),
    '60': PlaceInfo('Malaysia', '3.1390, 101.6869'),
    '61': PlaceInfo('Australia', '-33.8688, 151.2093'),
    '64': PlaceInfo('New Zealand', '-36.8509, 174.7645'),
    '44': PlaceInfo('United Kingdom', '51.5072, -0.1276'),
    '49': PlaceInfo('Germany', '52.5200, 13.4050'),
    '33': PlaceInfo('France', '48.8566, 2.3522'),
    '39': PlaceInfo('Italy', '41.9028, 12.4964'),
    '81': PlaceInfo('Japan', '35.6762, 139.6503'),
    '82': PlaceInfo('South Korea', '37.5665, 126.9780'),
    '86': PlaceInfo('China', '39.9042, 116.4074'),
    '27': PlaceInfo('South Africa', '-26.2041, 28.0473'),
    '1': PlaceInfo('United States / Canada', '37.0902, -95.7129'),
    '7': PlaceInfo('Russia / Kazakhstan', '55.7558, 37.6173'),
  };

  static const Map<String, PlaceInfo> indiaStdCodes = {
    '44': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707'),
    '452': PlaceInfo('Madurai, Tamil Nadu', '9.9252, 78.1198'),
    '422': PlaceInfo('Coimbatore, Tamil Nadu', '11.0168, 76.9558'),
    '431': PlaceInfo('Tiruchirappalli, Tamil Nadu', '10.7905, 78.7047'),
    '427': PlaceInfo('Salem, Tamil Nadu', '11.6643, 78.1460'),
    '462': PlaceInfo('Tirunelveli, Tamil Nadu', '8.7139, 77.7567'),
    '416': PlaceInfo('Vellore, Tamil Nadu', '12.9165, 79.1325'),
    '413': PlaceInfo('Puducherry', '11.9416, 79.8083'),
    '80': PlaceInfo('Bengaluru, Karnataka', '12.9716, 77.5946'),
    '40': PlaceInfo('Hyderabad, Telangana', '17.3850, 78.4867'),
    '484': PlaceInfo('Kochi, Kerala', '9.9312, 76.2673'),
    '471': PlaceInfo('Thiruvananthapuram, Kerala', '8.5241, 76.9366'),
    '22': PlaceInfo('Mumbai, Maharashtra', '19.0760, 72.8777'),
    '20': PlaceInfo('Pune, Maharashtra', '18.5204, 73.8567'),
    '11': PlaceInfo('New Delhi, NCR', '28.6139, 77.2090'),
    '33': PlaceInfo('Kolkata, West Bengal', '22.5726, 88.3639'),
    '79': PlaceInfo('Ahmedabad, Gujarat', '23.0225, 72.5714'),
    '141': PlaceInfo('Jaipur, Rajasthan', '26.9124, 75.7873'),
    '522': PlaceInfo('Lucknow, Uttar Pradesh', '26.8467, 80.9462'),
    '172': PlaceInfo('Chandigarh', '30.7333, 76.7794'),
    '891': PlaceInfo('Visakhapatnam, Andhra Pradesh', '17.6868, 83.2185'),
  };

  static const Map<String, PlaceInfo> indiaMobilePrefixes = {
    '9840': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707', 'Airtel'),
    '9841': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707', 'Vi (Vodafone Idea)'),
    '9444': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707', 'BSNL'),
    '9884': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707', 'Vi (Vodafone Idea)'),
    '9940': PlaceInfo('Chennai, Tamil Nadu', '13.0827, 80.2707', 'Airtel'),
    '9790': PlaceInfo('Tamil Nadu & Chennai', '11.1271, 78.6569', 'Airtel'),
    '9842': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'Airtel'),
    '9843': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'Vi (Vodafone Idea)'),
    '9443': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'BSNL'),
    '9442': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'BSNL'),
    '9944': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'Airtel'),
    '9600': PlaceInfo('Tamil Nadu & Chennai', '11.1271, 78.6569', 'Airtel'),
    '9003': PlaceInfo('Tamil Nadu & Chennai', '13.0827, 80.2707', 'Airtel'),
    '8056': PlaceInfo('Tamil Nadu & Chennai', '13.0827, 80.2707', 'Airtel'),
    '8870': PlaceInfo('Tamil Nadu', '11.1271, 78.6569', 'Airtel'),
    '9845': PlaceInfo('Karnataka (Bengaluru)', '12.9716, 77.5946', 'Airtel'),
    '9880': PlaceInfo('Karnataka (Bengaluru)', '12.9716, 77.5946', 'Airtel'),
    '9448': PlaceInfo('Karnataka', '15.3173, 75.7139', 'BSNL'),
    '9847': PlaceInfo('Kerala', '10.8505, 76.2711', 'Vi (Vodafone Idea)'),
    '9447': PlaceInfo('Kerala', '10.8505, 76.2711', 'BSNL'),
    '9848': PlaceInfo('Andhra Pradesh & Telangana', '17.3850, 78.4867', 'Vi (Vodafone Idea)'),
    '9849': PlaceInfo('Andhra Pradesh & Telangana', '17.3850, 78.4867', 'Airtel'),
    '9820': PlaceInfo('Mumbai, Maharashtra', '19.0760, 72.8777', 'Vi (Vodafone Idea)'),
    '9821': PlaceInfo('Mumbai, Maharashtra', '19.0760, 72.8777', 'Vi (Vodafone Idea)'),
    '9822': PlaceInfo('Maharashtra & Goa', '19.7515, 75.7139', 'Vi (Vodafone Idea)'),
    '9810': PlaceInfo('Delhi NCR', '28.6139, 77.2090', 'Airtel'),
    '9811': PlaceInfo('Delhi NCR', '28.6139, 77.2090', 'Vi (Vodafone Idea)'),
    '9830': PlaceInfo('Kolkata, West Bengal', '22.5726, 88.3639', 'Vi (Vodafone Idea)'),
    '9831': PlaceInfo('Kolkata, West Bengal', '22.5726, 88.3639', 'Airtel'),
    '9825': PlaceInfo('Gujarat', '22.2587, 71.1924', 'Vi (Vodafone Idea)'),
    '9829': PlaceInfo('Rajasthan', '27.0238, 74.2179', 'Airtel'),
    '9814': PlaceInfo('Punjab', '31.1471, 75.3412', 'Vi (Vodafone Idea)'),
  };

  static const Map<String, PlaceInfo> usAreaCodes = {
    '212': PlaceInfo('New York City, NY', '40.7128, -74.0060'),
    '646': PlaceInfo('New York City, NY', '40.7128, -74.0060'),
    '213': PlaceInfo('Los Angeles, CA', '34.0522, -118.2437'),
    '415': PlaceInfo('San Francisco, CA', '37.7749, -122.4194'),
    '312': PlaceInfo('Chicago, IL', '41.8781, -87.6298'),
    '202': PlaceInfo('Washington, DC', '38.9072, -77.0369'),
    '305': PlaceInfo('Miami, FL', '25.7617, -80.1918'),
    '512': PlaceInfo('Austin, TX', '30.2672, -97.7431'),
    '206': PlaceInfo('Seattle, WA', '47.6062, -122.3321'),
    '416': PlaceInfo('Toronto, Canada', '43.6532, -79.3832'),
  };

  static List<CodeItem> get directoryItems {
    final items = <CodeItem>[];
    countryTable.forEach((code, val) {
      items.add(CodeItem('+$code', val.name, 'ISD (Country)'));
    });
    indiaStdCodes.forEach((code, val) {
      items.add(CodeItem('0$code', val.name, 'STD (India)'));
    });
    return items;
  }

  static TrackRecord analyzeOffline(String rawInput) {
    final cleaned = rawInput.replaceAll(RegExp(r'[^0-9+]'), '');
    String digits = cleaned;
    bool hadPlus = cleaned.startsWith('+');
    if (hadPlus) {
      digits = cleaned.substring(1);
    } else if (digits.startsWith('00')) {
      digits = digits.substring(2);
      hadPlus = true;
    }

    String isd = '91';
    String country = 'India';
    String coords = '20.5937, 78.9629';
    String local = digits;
    String region = 'Unknown Region';
    String carrier = 'Unknown Carrier';
    String lineType = 'Unknown';

    if (hadPlus) {
      bool matched = false;
      for (final len in [3, 2, 1]) {
        if (digits.length > len) {
          final prefix = digits.substring(0, len);
          final found = countryTable[prefix];
          if (found != null) {
            isd = prefix;
            country = found.name;
            coords = found.coords;
            local = digits.substring(len);
            matched = true;
            break;
          }
        }
      }
      if (!matched) {
        isd = '?';
        country = 'International / Unlisted Code';
        coords = 'N/A';
      }
    } else {
      if (digits.startsWith('91') && digits.length == 12) {
        local = digits.substring(2);
      } else if (digits.startsWith('0') && digits.length > 5) {
        local = digits.substring(1);
      }
    }

    if (isd == '91') {
      if (local.startsWith('1800') || local.startsWith('1860')) {
        lineType = 'Toll-Free Service';
        region = 'All India (National)';
        carrier = 'Toll-Free Network';
      } else if (local.length == 10 && RegExp(r'^[6-9]').hasMatch(local)) {
        lineType = 'Mobile (GSM / 4G / 5G)';
        final p4 = local.substring(0, 4);
        final info = indiaMobilePrefixes[p4];
        if (info != null) {
          region = info.name;
          carrier = '${info.carrier} (Original Series)';
          coords = info.coords;
        } else {
          final first = local[0];
          region = 'India (National Mobile Circle)';
          if (first == '6') {
            carrier = 'Jio / Airtel / Vi (6xxx Series)';
          } else if (first == '7') {
            carrier = 'Jio / Airtel / Vi (7xxx Series)';
          } else if (first == '8') {
            carrier = 'Airtel / Jio / Vi (8xxx Series)';
          } else {
            carrier = 'Airtel / Vi / BSNL (9xxx Series)';
          }
        }
      } else {
        bool stdFound = false;
        for (final len in [3, 2]) {
          if (local.length >= len + 5) {
            final std = local.substring(0, len);
            final found = indiaStdCodes[std];
            if (found != null) {
              lineType = 'Landline (Fixed Line)';
              region = found.name;
              coords = found.coords;
              carrier = 'BSNL / Airtel / Local Fixed Line';
              stdFound = true;
              break;
            }
          }
        }
        if (!stdFound) {
          lineType = local.length < 7 ? 'Short Code / Invalid Length' : 'Landline / Special Number';
          region = 'India';
          carrier = 'Unknown';
        }
      }
    } else if (isd == '1' && local.length >= 10) {
      lineType = 'Mobile / Fixed Line (NANP)';
      final area = local.substring(0, 3);
      final found = usAreaCodes[area];
      if (found != null) {
        region = found.name;
        coords = found.coords;
      } else {
        region = 'North America (Area Code $area)';
      }
      carrier = 'US / Canada Carrier';
    } else if (isd == '44' && local.isNotEmpty) {
      if (local.startsWith('7')) {
        lineType = 'Mobile';
        region = 'United Kingdom (Mobile)';
      } else if (local.startsWith('20')) {
        lineType = 'Landline';
        region = 'London, United Kingdom';
      } else {
        lineType = 'Fixed / Special Line';
        region = 'United Kingdom';
      }
      carrier = 'UK Telecom Network';
    } else if (isd != '?') {
      lineType = 'International Number';
      region = country;
      carrier = 'Local Telecom Carrier';
    }

    final formatted = isd == '?' ? rawInput.trim() : '+$isd $local';
    return TrackRecord(
      number: formatted,
      country: country,
      isdCode: isd == '?' ? '-' : '+$isd',
      region: region,
      carrier: carrier,
      lineType: lineType,
      coordinates: coords,
      searchedAt: nowTimestamp(),
    );
  }

  static Future<TrackRecord> analyzeWithOptionalApi(String rawInput) async {
    final offline = analyzeOffline(rawInput);
    final apiKey = await TrackerDB.getApiKey();
    if (apiKey.isEmpty) return offline;

    try {
      final cleanDigits = offline.number.replaceAll(RegExp(r'[^0-9]'), '');
      final uri = Uri.http('apilayer.net', '/api/validate', {
        'access_key': apiKey,
        'number': cleanDigits,
        'format': '1',
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map && decoded['valid'] == true) {
          final apiCountry = (decoded['country_name'] ?? '').toString();
          final apiLocation = (decoded['location'] ?? '').toString();
          final apiCarrier = (decoded['carrier'] ?? '').toString();
          final apiLine = (decoded['line_type'] ?? '').toString();
          return offline.copyWith(
            country: apiCountry.isNotEmpty ? apiCountry : offline.country,
            region: apiLocation.isNotEmpty ? apiLocation : offline.region,
            carrier: apiCarrier.isNotEmpty ? apiCarrier : offline.carrier,
            lineType: apiLine.isNotEmpty ? apiLine.toUpperCase() : offline.lineType,
          );
        }
      }
    } catch (_) {
      // Fall back smoothly to offline analysis
    }
    return offline;
  }
}

// ==========================================
// 4. ROOT APP
// ==========================================
class SmileyyyTrackerApp extends StatelessWidget {
  const SmileyyyTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smileyyy Tracker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F3D6E),
          secondary: const Color(0xFF00897B),
        ),
        scaffoldBackgroundColor: const Color(0xFFF3F6FA),
        useMaterial3: true,
      ),
      home: const TrackerHomeShell(),
    );
  }
}

class TrackerHomeShell extends StatefulWidget {
  const TrackerHomeShell({super.key});

  @override
  State<TrackerHomeShell> createState() => _TrackerHomeShellState();
}

class _TrackerHomeShellState extends State<TrackerHomeShell> {
  int _selectedIndex = 0;
  List<TrackRecord> _history = [];

  @override
  void initState() {
    super.initState();
    _refreshHistory();
  }

  Future<void> _refreshHistory() async {
    final items = await TrackerDB.getHistory();
    if (mounted) setState(() => _history = items);
  }

  Future<void> _openSettingsDialog() async {
    final currentKey = await TrackerDB.getApiKey();
    if (!mounted) return;
    final keyCtrl = TextEditingController(text: currentKey);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Smileyyy Tracker Settings'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Optional Online Lookup (Numverify API):',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: keyCtrl,
                decoration: const InputDecoration(
                  hintText: 'Paste free API key (optional)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Leave blank to use built-in offline lookup.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const Divider(height: 24),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700),
                  icon: const Icon(Icons.delete_sweep),
                  label: const Text('Clear All Search History'),
                  onPressed: () async {
                    await TrackerDB.clearHistory();
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _refreshHistory();
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              await TrackerDB.saveApiKey(keyCtrl.text);
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Settings saved')),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      TrackNumberTab(onSaved: _refreshHistory),
      HistoryTab(history: _history, onChanged: _refreshHistory),
      const DirectoryTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F3D6E),
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.radar, size: 22),
            SizedBox(width: 8),
            Text('Smileyyy Tracker', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: _openSettingsDialog,
          ),
        ],
      ),
      body: screens[_selectedIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (idx) {
          setState(() => _selectedIndex = idx);
          if (idx == 1) _refreshHistory();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: 'Track'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
          NavigationDestination(icon: Icon(Icons.public), label: 'ISD / STD'),
        ],
      ),
    );
  }
}

// ==========================================
// 5. TAB 1: TRACK NUMBER
// ==========================================
class TrackNumberTab extends StatefulWidget {
  final VoidCallback onSaved;

  const TrackNumberTab({super.key, required this.onSaved});

  @override
  State<TrackNumberTab> createState() => _TrackNumberTabState();
}

class _TrackNumberTabState extends State<TrackNumberTab> {
  final TextEditingController _phoneCtrl = TextEditingController();
  TrackRecord? _currentResult;
  bool _loading = false;

  Future<void> _trackNumber() async {
    final raw = _phoneCtrl.text.trim();
    if (raw.replaceAll(RegExp(r'[^0-9]'), '').length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid phone number (at least 6 digits).')),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _loading = true);

    final analyzed = await NumberAnalyzer.analyzeWithOptionalApi(raw);
    final newId = await TrackerDB.saveRecord(analyzed);
    widget.onSaved();

    if (!mounted) return;
    setState(() {
      _currentResult = analyzed.copyWith(id: newId);
      _loading = false;
    });
  }

  void _openTagDialog() {
    final rec = _currentResult;
    if (rec == null || rec.id == null) return;
    String selectedTag = rec.tag;
    final noteCtrl = TextEditingController(text: rec.note);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: Text('Tag ${rec.number}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Select Category:', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: const ['Safe', 'Spam', 'Telemarketer', 'Important', 'Unknown'].map((t) {
                  return ChoiceChip(
                    label: Text(t),
                    selected: selectedTag == t,
                    onSelected: (_) => setDlgState(() => selectedTag = t),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Custom Note (e.g., Delivery / Office)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await TrackerDB.updateTagAndNote(rec.id!, selectedTag, noteCtrl.text.trim());
                widget.onSaved();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                setState(() {
                  _currentResult = rec.copyWith(tag: selectedTag, note: noteCtrl.text.trim());
                });
              },
              child: const Text('Save Tag'),
            ),
          ],
        ),
      ),
    );
  }

  void _copySummary() {
    final r = _currentResult;
    if (r == null) return;
    final summary = 'Smileyyy Tracker Report\n'
        'Number: ${r.number}\n'
        'Country: ${r.country} (${r.isdCode})\n'
        'Region / Circle: ${r.region}\n'
        'Carrier: ${r.carrier}\n'
        'Line Type: ${r.lineType}\n'
        'Region Coords: ${r.coordinates}\n'
        'Tag: ${r.tag}';
    Clipboard.setData(ClipboardData(text: summary));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Tracking report copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final res = _currentResult;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Enter Phone Number',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F3D6E)),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Include +country code for international numbers (e.g., +91 98401 12345 or +1 212 555 0199)',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      hintText: '+91 98401 12345',
                      prefixIcon: const Icon(Icons.phone_android),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _phoneCtrl.clear(),
                      ),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    onSubmitted: (_) => _trackNumber(),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F3D6E),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                    label: Text(
                      _loading ? 'ANALYZING...' : 'TRACK NUMBER',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    onPressed: _loading ? null : _trackNumber,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (res != null)
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            res.number,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0F3D6E),
                            ),
                          ),
                        ),
                        Chip(
                          label: Text(res.tag, style: const TextStyle(color: Colors.white, fontSize: 12)),
                          backgroundColor: tagColor(res.tag),
                        ),
                      ],
                    ),
                    const Divider(),
                    _infoRow(Icons.flag, 'Country', '${res.country} (${res.isdCode})'),
                    _infoRow(Icons.location_on, 'Region / Circle', res.region),
                    _infoRow(Icons.sim_card, 'Carrier', res.carrier),
                    _infoRow(Icons.phone_in_talk, 'Line Type', res.lineType),
                    _infoRow(Icons.explore, 'Approx. Coordinates', res.coordinates),
                    if (res.note.isNotEmpty) _infoRow(Icons.note, 'Saved Note', res.note),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: const Text(
                        'Note: Shows registered telecom circle and original carrier prefix. Ported numbers (MNP) may currently use a different operator.',
                        style: TextStyle(fontSize: 11.5, color: Colors.black87),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.label_outline),
                            label: const Text('Tag / Note'),
                            onPressed: _openTagDialog,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF00897B),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.copy),
                            label: const Text('Copy Report'),
                            onPressed: _copySummary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: const Color(0xFF0F3D6E)),
          const SizedBox(width: 10),
          SizedBox(
            width: 125,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.black54)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

Color tagColor(String tag) {
  switch (tag) {
    case 'Safe':
      return Colors.green.shade700;
    case 'Spam':
      return Colors.red.shade700;
    case 'Telemarketer':
      return Colors.orange.shade800;
    case 'Important':
      return Colors.indigo.shade700;
    default:
      return Colors.blueGrey;
  }
}

// ==========================================
// 6. TAB 2: HISTORY & TAGGED NUMBERS
// ==========================================
class HistoryTab extends StatefulWidget {
  final List<TrackRecord> history;
  final VoidCallback onChanged;

  const HistoryTab({super.key, required this.history, required this.onChanged});

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.history.where((item) {
      if (_filter.isEmpty) return true;
      final q = _filter.toLowerCase();
      return item.number.toLowerCase().contains(q) ||
          item.region.toLowerCase().contains(q) ||
          item.tag.toLowerCase().contains(q) ||
          item.note.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Search history by number, region, or tag...',
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
            ),
            onChanged: (v) => setState(() => _filter = v.trim()),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('No tracked numbers yet.'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final r = filtered[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: tagColor(r.tag),
                          foregroundColor: Colors.white,
                          child: const Icon(Icons.phone, size: 18),
                        ),
                        title: Text(r.number, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          '${r.region} • ${r.carrier}\n${r.tag}${r.note.isNotEmpty ? ' — ${r.note}' : ''} (${r.searchedAt})',
                        ),
                        isThreeLine: true,
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            if (r.id != null) {
                              await TrackerDB.deleteRecord(r.id!);
                              widget.onChanged();
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ==========================================
// 7. TAB 3: ISD & STD CODE DIRECTORY
// ==========================================
class DirectoryTab extends StatefulWidget {
  const DirectoryTab({super.key});

  @override
  State<DirectoryTab> createState() => _DirectoryTabState();
}

class _DirectoryTabState extends State<DirectoryTab> {
  String _query = '';
  final List<CodeItem> _allCodes = NumberAnalyzer.directoryItems;

  @override
  Widget build(BuildContext context) {
    final matches = _allCodes.where((c) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return c.code.toLowerCase().contains(q) ||
          c.place.toLowerCase().contains(q) ||
          c.category.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Search city, country, or code (e.g., Chennai, 044, +971)...',
              prefixIcon: const Icon(Icons.travel_explore),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: matches.length,
            itemBuilder: (ctx, i) {
              final item = matches[i];
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F3D6E),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      item.code,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                  title: Text(item.place, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(item.category),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
