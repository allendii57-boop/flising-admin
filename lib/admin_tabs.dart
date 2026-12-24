import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'main.dart';

class AdminHome extends StatefulWidget {
  final String token;
  final String refreshToken;
  final String adminEmail;
  final VoidCallback onLogout;
  const AdminHome({
    super.key,
    required this.token,
    required this.refreshToken,
    this.adminEmail = 'allendii57@gmail.com',
    required this.onLogout,
  });
  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> {
  int _tab = 0;
  late String _tok;
  late String _refreshTok;
  bool _refreshing = false;
  Timer? _timer;
  Map<String, dynamic> _drivers = {};
  Map<String, dynamic> _rides = {};
  Map<String, dynamic> _passengers = {};
  Map<String, dynamic> _settlements = {};
  Map<String, dynamic> _fareSettings = {};
  Map<String, dynamic> _sosAlerts = {};
  Map<String, dynamic> _sosSettings = {};

  @override
  void initState() {
    super.initState();
    _tok = widget.token;
    _refreshTok = widget.refreshToken;
    _sync();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _sync());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<bool> _refreshAuthToken() async {
    if (_refreshing || _refreshTok.isEmpty) return false;
    _refreshing = true;
    try {
      final r = await http.post(
        Uri.parse('https://securetoken.googleapis.com/v1/token?key=$kApiKey'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: 'grant_type=refresh_token&refresh_token=$_refreshTok',
      );
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        if (d is Map && d['id_token'] is String) {
          _tok = d['id_token'] as String;
          if (d['refresh_token'] is String) _refreshTok = d['refresh_token'] as String;
          return true;
        }
      }
    } catch (_) {} finally {
      _refreshing = false;
    }
    return false;
  }

  Map<String, dynamic> _parseNodeMap(http.Response r, Map<String, dynamic> fallback, {bool mapEntriesOnly = true}) {
    if (r.statusCode != 200) return fallback;
    final decoded = jsonDecode(r.body);
    if (decoded is! Map) return {};
    final raw = decoded.cast<String, dynamic>();
    if (!mapEntriesOnly) return raw;
    return Map<String, dynamic>.fromEntries(raw.entries.where((e) => e.value is Map));
  }

  Future<void> _sync({bool retried = false}) async {
    try {
      final res = await Future.wait([
        http.get(Uri.parse('$kDbUrl/drivers.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/rides.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/users/passengers.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/settlements.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/settings/fares.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/sos_alerts.json?auth=$_tok')),
        http.get(Uri.parse('$kDbUrl/settings/sos.json?auth=$_tok')),
      ]);
      if (!mounted) return;
      if (!retried && res.any((r) => r.statusCode == 401)) {
        if (await _refreshAuthToken()) {
          await _sync(retried: true);
        }
        return;
      }
      setState(() {
        _drivers = _parseNodeMap(res[0], _drivers);
        _rides = _parseNodeMap(res[1], _rides);
        _passengers = _parseNodeMap(res[2], _passengers);
        _settlements = _parseNodeMap(res[3], _settlements);
        _fareSettings = _parseNodeMap(res[4], _fareSettings, mapEntriesOnly: false);
        _sosAlerts = _parseNodeMap(res[5], _sosAlerts);
        _sosSettings = _parseNodeMap(res[6], _sosSettings, mapEntriesOnly: false);
      });
    } catch (_) {}
  }

  Future<void> _patch(String path, Map<String, dynamic> body) async {
    var r = await http.patch(Uri.parse('$kDbUrl/$path.json?auth=$_tok'), body: jsonEncode(body));
    if (r.statusCode == 401 && await _refreshAuthToken()) {
      await http.patch(Uri.parse('$kDbUrl/$path.json?auth=$_tok'), body: jsonEncode(body));
    }
    await _sync();
  }

  Future<void> _deleteNode(String path) async {
    var r = await http.delete(Uri.parse('$kDbUrl/$path.json?auth=$_tok'));
    if (r.statusCode == 401 && await _refreshAuthToken()) {
      await http.delete(Uri.parse('$kDbUrl/$path.json?auth=$_tok'));
    }
    await _sync();
  }

  Future<void> _purgeDriverCompletely(String uid) async {
    final futures = <Future>[
      http.delete(Uri.parse('$kDbUrl/drivers/$uid.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/users/drivers/$uid.json?auth=$_tok')),
      http.patch(Uri.parse('$kDbUrl/deleted_accounts.json?auth=$_tok'), body: jsonEncode({uid: true})),
    ];
    for (final e in _rides.entries) {
      if (e.value is Map && (e.value as Map)['assignedDriverId'] == uid) {
        futures.add(http.delete(Uri.parse('$kDbUrl/rides/${e.key}.json?auth=$_tok')));
        futures.add(http.delete(Uri.parse('$kDbUrl/chats/${e.key}.json?auth=$_tok')));
      }
    }
    await Future.wait(futures);
    await _sync();
  }

  Future<void> _purgePassengerCompletely(String uid) async {
    final futures = <Future>[
      http.delete(Uri.parse('$kDbUrl/users/passengers/$uid.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/passengers/$uid.json?auth=$_tok')),
      http.patch(Uri.parse('$kDbUrl/deleted_accounts.json?auth=$_tok'), body: jsonEncode({uid: true})),
    ];
    for (final e in _rides.entries) {
      if (e.value is Map && (e.value as Map)['passengerId'] == uid) {
        futures.add(http.delete(Uri.parse('$kDbUrl/rides/${e.key}.json?auth=$_tok')));
        futures.add(http.delete(Uri.parse('$kDbUrl/chats/${e.key}.json?auth=$_tok')));
      }
    }
    await Future.wait(futures);
    await _sync();
  }

  Future<void> _wipeAllRidesAndChats() async {
    await Future.wait([
      http.delete(Uri.parse('$kDbUrl/rides.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/chats.json?auth=$_tok')),
    ]);
    await _sync();
  }

  Future<void> _forceAllDriversOffline() async {
    final futures = <Future>[];
    for (final uid in _drivers.keys) {
      futures.add(http.patch(Uri.parse('$kDbUrl/drivers/$uid.json?auth=$_tok'), body: jsonEncode({'isOnline': false})));
    }
    await Future.wait(futures);
    await _sync();
  }

  Future<void> _factoryResetDatabase() async {
    final tombstones = <String, dynamic>{};
    for (final uid in _drivers.keys) tombstones[uid] = true;
    for (final uid in _passengers.keys) tombstones[uid] = true;
    await Future.wait([
      if (tombstones.isNotEmpty)
        http.patch(Uri.parse('$kDbUrl/deleted_accounts.json?auth=$_tok'), body: jsonEncode(tombstones)),
      http.delete(Uri.parse('$kDbUrl/rides.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/chats.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/drivers.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/users.json?auth=$_tok')),
      http.delete(Uri.parse('$kDbUrl/passengers.json?auth=$_tok')),
    ]);
    await _sync();
  }

  double _fare(dynamic v) => double.tryParse((v ?? '').toString().replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
  String _fmt(dynamic ts) => ts is num ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(ts.toInt())) : 'No date';

  String _driverFullName(Map r) {
    final direct = (r['driverName'] ?? '').toString().trim();
    if (direct.isNotEmpty && direct != 'Flising Driver') return direct;
    final dId = r['assignedDriverId']?.toString();
    if (dId != null && _drivers[dId] is Map) {
      final dMap = _drivers[dId] as Map;
      final prof = dMap['profile'] is Map ? dMap['profile'] as Map : {};
      final full = (prof['fullName'] ?? dMap['name'] ?? '').toString().trim();
      if (full.isNotEmpty) return full;
    }
    return direct.isNotEmpty ? direct : 'Unassigned';
  }

  Widget _adminDocThumb(String label, String? url) {
    final hasUrl = url != null && url.toString().trim().isNotEmpty;
    return Expanded(
      child: GestureDetector(
        onTap: hasUrl ? () => launchUrl(Uri.parse(url.toString())) : null,
        child: Container(
          height: 86,
          margin: const EdgeInsets.only(right: 6),
          decoration: BoxDecoration(
            color: kSurface2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: hasUrl ? kOrange.withOpacity(0.6) : Colors.white12),
            image: hasUrl ? DecorationImage(image: NetworkImage(url.toString()), fit: BoxFit.cover) : null,
          ),
          alignment: Alignment.bottomLeft,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: const BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(7)),
            ),
            child: Text(
              hasUrl ? label : '$label (None)',
              style: TextStyle(color: hasUrl ? Colors.white : Colors.white38, fontSize: 10, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      backgroundColor: isError ? kRed : kGreen,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _confirmAndDelete({
    required String title,
    required String targetName,
    required Future<void> Function() onVerifiedDelete,
  }) async {
    final passCtrl = TextEditingController();
    bool checking = false;
    String? errText;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: kSurface,
          title: Text(title, style: const TextStyle(color: kRed, fontWeight: FontWeight.bold, fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Permanently delete "$targetName"?'),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(hintText: 'Enter Admin Password', filled: true, fillColor: kSurface2),
              ),
              if (errText != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(errText!, style: const TextStyle(color: kRed, fontSize: 12))),
            ],
          ),
          actions: [
            TextButton(onPressed: checking ? null : () => Navigator.pop(ctx), child: const Text('CANCEL')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kRed),
              onPressed: checking
                  ? null
                  : () async {
                      if (passCtrl.text.isEmpty) {
                        setSt(() => errText = 'Password required');
                        return;
                      }
                      setSt(() { checking = true; errText = null; });
                      final email = widget.adminEmail.isNotEmpty ? widget.adminEmail : 'allendii57@gmail.com';
                      final r = await http.post(
                        Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$kApiKey'),
                        headers: {'Content-Type': 'application/json'},
                        body: jsonEncode({'email': email, 'password': passCtrl.text, 'returnSecureToken': true}),
                      );
                      if (r.statusCode != 200) {
                        setSt(() { checking = false; errText = 'Wrong admin password!'; });
                        return;
                      }
                      await onVerifiedDelete();
                      if (mounted) Navigator.pop(ctx);
                      _snack('Deleted $targetName');
                    },
              child: const Text('DELETE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, double> _calcPeriods(Iterable completedRides) {
    final now = DateTime.now();
    final cut7 = now.subtract(const Duration(days: 7));
    final cut14 = now.subtract(const Duration(days: 14));
    final cut30 = now.subtract(const Duration(days: 30));
    double today = 0, w1 = 0, w2 = 0, m1 = 0, total = 0;
    for (final r in completedRides) {
      if (r['status'] != 'COMPLETED') continue;
      final f = _fare(r['fare']);
      total += f;
      if (r['timestamp'] is num) {
        final dt = DateTime.fromMillisecondsSinceEpoch((r['timestamp'] as num).toInt());
        if (dt.year == now.year && dt.month == now.month && dt.day == now.day) today += f;
        if (dt.isAfter(cut7)) w1 += f;
        if (dt.isAfter(cut14)) w2 += f;
        if (dt.isAfter(cut30)) m1 += f;
      }
    }
    return {'today': today, 'w1': w1, 'w2': w2, 'm1': m1, 'total': total};
  }

  Widget _periodCard(String title, double gross) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.white12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: kOrange, fontWeight: FontWeight.bold, fontSize: 12)),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('Gross: K ${gross.toStringAsFixed(2)}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
          Text('Driver 90%: K ${(gross * 0.9).toStringAsFixed(2)}', style: const TextStyle(color: kGreen, fontSize: 12, fontWeight: FontWeight.bold)),
          Text('Flising 10%: K ${(gross * 0.1).toStringAsFixed(2)}', style: const TextStyle(color: kOrange, fontSize: 12, fontWeight: FontWeight.bold)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [_dashTab(), _driversTab(), _mapTab(), _ridesTab(), _usersTab(), _revTab()];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kSurface,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0D1117),
                border: Border.all(color: kOrange, width: 1.5),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/flising_admin.jpg',
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text('FLISING ADMIN PORTAL', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.tune, color: kOrange), tooltip: 'Fare Settings', onPressed: _openFareSettingsDialog),
          IconButton(icon: const Icon(Icons.refresh, color: kOrange), onPressed: _sync),
          IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout),
        ],
      ),
      body: Column(children: [_sosAlertBanner(), Expanded(child: pages[_tab])]),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tab,
        onTap: (i) => setState(() => _tab = i),
        backgroundColor: kSurface,
        selectedItemColor: kOrange,
        unselectedItemColor: Colors.white54,
        type: BottomNavigationBarType.fixed,
        selectedFontSize: 11,
        unselectedFontSize: 10,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard_outlined), label: 'Dashboard'),
          BottomNavigationBarItem(icon: Icon(Icons.directions_car_outlined), label: 'Drivers'),
          BottomNavigationBarItem(icon: Icon(Icons.map_outlined), label: 'Live Map'),
          BottomNavigationBarItem(icon: Icon(Icons.route_outlined), label: 'Rides'),
          BottomNavigationBarItem(icon: Icon(Icons.people_outline), label: 'Users'),
          BottomNavigationBarItem(icon: Icon(Icons.payments_outlined), label: 'Revenue'),
        ],
      ),
    );
  }

  Future<void> _openFareSettingsDialog() async {
    double readVal(String key, double def) {
      final v = _fareSettings[key];
      if (v is num) return v.toDouble();
      return double.tryParse(v?.toString() ?? '') ?? def;
    }

    final carFlagCtrl = TextEditingController(text: readVal('carFlagfall', 5.0).toStringAsFixed(2));
    final carKmCtrl = TextEditingController(text: readVal('carPerKm', 6.70).toStringAsFixed(2));
    final bikeFlagCtrl = TextEditingController(text: readVal('bikeFlagfall', 3.0).toStringAsFixed(2));
    final bikeKmCtrl = TextEditingController(text: readVal('bikePerKm', 6.00).toStringAsFixed(2));
    final sendKmCtrl = TextEditingController(text: readVal('sendPerKm', 6.00).toStringAsFixed(2));
    final policeCtrl = TextEditingController(text: (_sosSettings['policeNumber'] ?? '112').toString());
    final supportCtrl = TextEditingController(text: (_sosSettings['supportNumber'] ?? '').toString());
    bool saving = false;

    Widget rateField(String label, TextEditingController ctrl, VoidCallback onChanged) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => onChanged(),
          style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(
            labelText: label,
            prefixText: 'K ',
            prefixStyle: const TextStyle(color: kOrange, fontWeight: FontWeight.bold),
            labelStyle: const TextStyle(color: Colors.white70, fontSize: 13),
            filled: true,
            fillColor: kSurface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white12),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: kOrange),
            ),
          ),
        ),
      );
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final cf = double.tryParse(carFlagCtrl.text.trim()) ?? 5.0;
          final ck = double.tryParse(carKmCtrl.text.trim()) ?? 6.7;
          final bf = double.tryParse(bikeFlagCtrl.text.trim()) ?? 3.0;
          final bk = double.tryParse(bikeKmCtrl.text.trim()) ?? 6.0;
          final sampleCar = (cf + 2 * ck).floorToDouble();
          final sampleBike = (bf + 2 * bk).floorToDouble();

          return AlertDialog(
            backgroundColor: kSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: kOrange.withOpacity(0.4)),
            ),
            title: const Row(
              children: [
                Icon(Icons.tune, color: kOrange, size: 20),
                SizedBox(width: 8),
                Text('ICCC Fare Settings', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Updates apply live to all Flising Ride passenger phones.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  rateField('Car Flagfall (Base Fee)', carFlagCtrl, () => setDlgState(() {})),
                  rateField('Car Rate per km', carKmCtrl, () => setDlgState(() {})),
                  rateField('Motorcycle Flagfall (Base Fee)', bikeFlagCtrl, () => setDlgState(() {})),
                  rateField('Motorcycle Rate per km', bikeKmCtrl, () => setDlgState(() {})),
                  rateField('Send Delivery Rate per km', sendKmCtrl, () => setDlgState(() {})),
                  const Divider(color: Colors.white12, height: 22),
                  const Text('SOS Emergency Numbers', style: TextStyle(color: kRed, fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextField(
                      controller: policeCtrl,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        labelText: 'Emergency / Police Number',
                        labelStyle: const TextStyle(color: Colors.white70, fontSize: 13),
                        filled: true,
                        fillColor: kSurface2,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextField(
                      controller: supportCtrl,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        labelText: 'Flising Support Hotline (optional)',
                        hintText: 'e.g. +675 7XXX XXXX',
                        hintStyle: const TextStyle(color: Colors.white30, fontSize: 12),
                        labelStyle: const TextStyle(color: Colors.white70, fontSize: 13),
                        filled: true,
                        fillColor: kSurface2,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: kOrange.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: kOrange.withOpacity(0.35)),
                    ),
                    child: Text(
                      '2 km Estimate Preview:\nCar: K ${sampleCar.toStringAsFixed(2)}  •  Motorcycle: K ${sampleBike.toStringAsFixed(2)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: kOrange, foregroundColor: Colors.white),
                onPressed: saving
                    ? null
                    : () async {
                        final carFlag = double.tryParse(carFlagCtrl.text.trim());
                        final carKm = double.tryParse(carKmCtrl.text.trim());
                        final bikeFlag = double.tryParse(bikeFlagCtrl.text.trim());
                        final bikeKm = double.tryParse(bikeKmCtrl.text.trim());
                        final sendKm = double.tryParse(sendKmCtrl.text.trim());
                        if ([carFlag, carKm, bikeFlag, bikeKm, sendKm].any((v) => v == null || v < 0)) {
                          _snack('Enter valid positive numbers for all fare fields.', isError: true);
                          return;
                        }
                        setDlgState(() => saving = true);
                        try {
                          await _patch('settings/fares', {
                            'carFlagfall': carFlag,
                            'carPerKm': carKm,
                            'bikeFlagfall': bikeFlag,
                            'bikePerKm': bikeKm,
                            'sendPerKm': sendKm,
                            'updatedAt': DateTime.now().millisecondsSinceEpoch,
                          });
                          await _patch('settings/sos', {
                            'policeNumber': policeCtrl.text.trim().isEmpty ? '112' : policeCtrl.text.trim(),
                            'supportNumber': supportCtrl.text.trim(),
                            'updatedAt': DateTime.now().millisecondsSinceEpoch,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          _snack('Fare rates updated live for all riders!');
                        } catch (e) {
                          setDlgState(() => saving = false);
                          _snack('Failed to save fares: $e', isError: true);
                        }
                      },
                child: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Save Fares', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sosAlertBanner() {
    final active = _sosAlerts.entries
        .where((e) => e.value is Map && (e.value as Map)['status'] == 'ACTIVE')
        .toList();
    if (active.isEmpty) return const SizedBox.shrink();

    active.sort((a, b) {
      final ta = ((a.value as Map)['timestamp'] as num?)?.toInt() ?? 0;
      final tb = ((b.value as Map)['timestamp'] as num?)?.toInt() ?? 0;
      return tb.compareTo(ta);
    });

    return Container(
      width: double.infinity,
      color: const Color(0xFFB71C1C),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: active.map((entry) {
          final id = entry.key;
          final m = entry.value as Map;
          final role = (m['role'] ?? 'user').toString().toUpperCase();
          final name = (m['userName'] ?? 'Unknown').toString();
          final phone = (m['userPhone'] ?? '').toString().trim();
          final other = (m['otherPartyName'] ?? '').toString().trim();
          final lat = (m['lat'] as num?)?.toDouble();
          final lng = (m['lng'] as num?)?.toDouble();
          final timeStr = _fmt(m['timestamp']);

          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black38,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white38),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 20),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'SOS ALERT ($role): $name',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    Text(timeStr, style: const TextStyle(color: Colors.white70, fontSize: 10)),
                  ],
                ),
                if (other.isNotEmpty || phone.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      [if (phone.isNotEmpty) 'Phone: $phone', if (other.isNotEmpty) 'With: $other'].join('  \u2022  '),
                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (phone.isNotEmpty)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: kGreen, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.phone, size: 15),
                        label: const Text('Call', style: TextStyle(fontSize: 12)),
                        onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(' ', ''))),
                      ),
                    if (lat != null && lng != null)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: kOrange, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.location_on, size: 15),
                        label: const Text('Open Map', style: TextStyle(fontSize: 12)),
                        onPressed: () => launchUrl(
                          Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng'),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white70), visualDensity: VisualDensity.compact),
                      icon: const Icon(Icons.check_circle_outline, size: 15),
                      label: const Text('Mark Resolved', style: TextStyle(fontSize: 12)),
                      onPressed: () async {
                        await _patch('sos_alerts/$id', {
                          'status': 'RESOLVED',
                          'resolvedAt': DateTime.now().millisecondsSinceEpoch,
                        });
                        _snack('SOS alert marked resolved.');
                      },
                    ),
                  ],
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _stat(String label, String val, Color col, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 165,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(10), border: Border(top: BorderSide(color: col, width: 3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(val, style: TextStyle(color: col, fontSize: 20, fontWeight: FontWeight.bold)),
        ]),
      ),
    );
  }

  Widget _dashTab() {
    final rList = _rides.values.whereType().toList();
    final dList = _drivers.values.whereType().toList();
    final p = _calcPeriods(rList);
    final verified = dList.where((d) => (d['profile'] is Map) && d['profile']['isVerified'] == true).toList();
    final online = verified.where((d) => d['isOnline'] == true).length;
    final pending = dList.where((d) => (d['profile'] is Map) && d['profile']['pendingApproval'] == true && d['profile']['isVerified'] != true).length;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        _stat('TODAY GROSS', 'K ${p['today']!.toStringAsFixed(2)}', kGreen, onTap: () => setState(() => _tab = 5)),
        _stat('FLISING 10%', 'K ${(p['today']! * 0.1).toStringAsFixed(2)}', kOrange, onTap: () => setState(() => _tab = 5)), _stat('ONLINE DRIVERS', '$online / ${verified.length}', kGreen, onTap: () => setState(() => _tab = 2)), _stat('PENDING DRIVERS', '$pending', pending > 0 ? kRed : Colors.white54, onTap: () => setState(() => _tab = 1)),
        _stat('TOTAL RIDES', '${rList.length}', Colors.white, onTap: () => setState(() => _tab = 3)), _stat('PASSENGERS', '${_passengers.length}', Colors.white70, onTap: () => setState(() => _tab = 4)),
      ]),
      const SizedBox(height: 18),
      _periodCard('WEEKLY (LAST 7 DAYS)', p['w1']!),
      _periodCard('2 WEEKS (LAST 14 DAYS)', p['w2']!),
      _periodCard('MONTHLY (LAST 30 DAYS)', p['m1']!),
      _periodCard('ALL-TIME TOTAL', p['total']!),
      const SizedBox(height: 20),
      const Text('FIREBASE DATABASE CONTROLS', style: TextStyle(color: kOrange, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 1)),
      const SizedBox(height: 10),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kSurface2, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
            icon: const Icon(Icons.power_settings_new, color: kOrange, size: 18),
            label: const Text('FORCE ALL DRIVERS OFFLINE', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
            onPressed: () => _confirmAndDelete(
              title: 'FORCE ALL DRIVERS OFFLINE',
              targetName: 'all online driver sessions',
              onVerifiedDelete: _forceAllDriversOffline,
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kRed.withOpacity(0.85), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
            icon: const Icon(Icons.cleaning_services_outlined, color: Colors.white, size: 18),
            label: const Text('WIPE ALL RIDE HISTORIES', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
            onPressed: () => _confirmAndDelete(
              title: 'WIPE ALL RIDES & CHATS',
              targetName: 'ALL ride histories and earnings records',
              onVerifiedDelete: _wipeAllRidesAndChats,
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kRed, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
            icon: const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 18),
            label: const Text('FACTORY RESET DATABASE', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
            onPressed: () => _confirmAndDelete(
              title: 'FACTORY RESET ENTIRE DATABASE',
              targetName: 'ALL drivers, passengers, rides, and chats',
              onVerifiedDelete: _factoryResetDatabase,
            ),
          ),
        ],
      ),
    ]);
  }

  Map<String, dynamic> _driverRatingStats(String uid) {
    int count = 0;
    double sum = 0;
    for (final e in _rides.entries) {
      if (e.value is! Map) continue;
      final r = e.value as Map;
      if (r['assignedDriverId'] == uid && r['rating'] is num && (r['rating'] as num) > 0) {
        sum += (r['rating'] as num).toDouble();
        count++;
      }
    }
    return {'count': count, 'avg': count > 0 ? sum / count : 0.0};
  }

  Widget _driversTab() {
    final entries = _drivers.entries.where((e) => e.value is Map).toList();
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: entries.length,
      itemBuilder: (ctx, i) {
        final uid = entries[i].key;
        final d = (entries[i].value as Map).cast<String, dynamic>();
        final p = (d['profile'] as Map?)?.cast<String, dynamic>() ?? {};
        final verified = p['isVerified'] == true;
        final pending = p['pendingApproval'] == true && !verified;
        final online = d['isOnline'] == true && verified;
        final name = (p['fullName'] ?? d['name'] ?? 'Driver').toString();
        final vType = (p['vehicleType'] ?? 'car').toString();
          final carModel = (p['carModel'] ?? p['vehicleModel'] ?? '').toString();
          final plate = (p['plateNumber'] ?? '').toString();
          final carChanged = p['vehicleChangeSubmitted'] == true;
        final photo = (p['profileImageUrl'] ?? '').toString();
        final rStats = _driverRatingStats(uid);
        final rCount = rStats['count'] as int;
        final rAvg = rStats['avg'] as double;
        final ratingBadge = rCount > 0 ? ' • ⭐ ${rAvg.toStringAsFixed(1)} ($rCount)' : ' • ⭐ New';

        return Card(
          color: kSurface,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            onTap: () => _driverDetailDialog(uid, d),
            leading: CircleAvatar(
              backgroundColor: kSurface2,
              backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
              child: photo.isEmpty ? const Icon(Icons.person, color: Colors.white54) : null,
            ),
            title: Text('$name ${online ? "🟢 ONLINE" : ""}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${verified ? "✅ VERIFIED" : (pending ? "⏳ PENDING" : "❌ UNVERIFIED")} • $vType${carModel.isNotEmpty ? " • $carModel" : ""}${plate.isNotEmpty ? " ($plate)" : ""}${carChanged ? " • 🚗 CAR UPDATED" : ""}$ratingBadge'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: kOrange),
                  onPressed: () => _driverDetailDialog(uid, d),
                  child: const Text('PROFILE', style: TextStyle(color: Colors.white, fontSize: 11)),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: kRed),
                  onPressed: () => _confirmAndDelete(
                    title: 'DELETE DRIVER',
                    targetName: name,
                    onVerifiedDelete: () => _purgeDriverCompletely(uid),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<bool> _sendDriverWelcomeEmail({
    required String driverEmail,
    required String driverName,
    required String vehicleType,
  }) async {
    if (driverEmail.trim().isEmpty) return false;
    try {
      final res = await http.post(
        Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
        headers: {
          'Content-Type': 'application/json',
          'origin': 'https://flisingtechnologies.com',
        },
        body: jsonEncode({
          'service_id': 'service_jb6hh4q',
          'template_id': 'template_bknsq48',
          'user_id': 'tOGsH_WSEa8_Bwyav',
          'template_params': {
            'email': driverEmail.trim(),
            'driver_name': driverName.trim().isEmpty ? 'Driver' : driverName.trim(),
            'vehicle_type': vehicleType.trim().isEmpty ? 'Approved Vehicle' : vehicleType.trim(),
          },
        }),
      );
      if (res.statusCode == 200) return true;
      debugPrint('EmailJS failed (${res.statusCode}): ${res.body}');
      return false;
    } catch (e) {
      debugPrint('EmailJS error: $e');
      return false;
    }
  }

  void _driverDetailDialog(String uid, Map<String, dynamic> d) {
    final p = (d['profile'] as Map?)?.cast<String, dynamic>() ?? {};
    final name = (p['fullName'] ?? d['name'] ?? 'Driver').toString();
    String vType = (p['vehicleType'] ?? 'car').toString().toLowerCase() == 'motorcycle' ? 'motorcycle' : 'car';
    final modelC = TextEditingController(text: (p['carModel'] ?? p['vehicleModel'] ?? '').toString());
    final colorC = TextEditingController(text: (p['vehicleColor'] ?? '').toString());
    final plateC = TextEditingController(text: (p['plateNumber'] ?? '').toString());
    final phoneC = TextEditingController(text: (p['phoneNumber'] ?? p['phone'] ?? '').toString());

    final driverRides = _rides.entries
        .where((e) => e.value is Map && (e.value as Map)['assignedDriverId'] == uid)
        .toList()
      ..sort((a, b) => (((b.value as Map)['timestamp'] ?? 0) as num).compareTo(((a.value as Map)['timestamp'] ?? 0) as num));
    final stats = _calcPeriods(driverRides.map((e) => e.value as Map));
    final rStats = _driverRatingStats(uid);
    final rCount = rStats['count'] as int;
    final rAvg = rStats['avg'] as double;
    final ratingLabel = rCount > 0 ? '  ⭐ ${rAvg.toStringAsFixed(1)} ($rCount)' : '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: kSurface,
          title: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Expanded(child: Text('$name$ratingLabel')),
            IconButton(
              icon: const Icon(Icons.delete_forever, color: kRed),
              onPressed: () {
                Navigator.pop(ctx);
                _confirmAndDelete(title: 'DELETE DRIVER', targetName: name, onVerifiedDelete: () => _purgeDriverCompletely(uid));
              },
            ),
          ]),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                    _adminDocThumb('Profile Photo', p['profileImageUrl']?.toString()),
                    _adminDocThumb('Licence', p['licenseImageUrl']?.toString()),
                    _adminDocThumb('Car Photo', p['vehicleImageUrl']?.toString()),
                  ]),
                  const SizedBox(height: 10),
                _periodCard('WEEKLY (7 DAYS)', stats['w1']!),
                _periodCard('2 WEEKS (14 DAYS)', stats['w2']!),
                _periodCard('MONTHLY (30 DAYS)', stats['m1']!),
                _periodCard('ALL-TIME TOTAL', stats['total']!),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: ChoiceChip(label: const Text('Car (K6.70)'), selected: vType == 'car', selectedColor: kOrange, onSelected: (_) => setSt(() => vType = 'car'))),
                  const SizedBox(width: 8),
                  Expanded(child: ChoiceChip(label: const Text('Bike (K6.00)'), selected: vType == 'motorcycle', selectedColor: kOrange, onSelected: (_) => setSt(() => vType = 'motorcycle'))),
                ]),
                const SizedBox(height: 8),
                TextField(controller: modelC, decoration: const InputDecoration(labelText: 'Make & Model', filled: true, fillColor: kSurface2)),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: TextField(controller: colorC, decoration: const InputDecoration(labelText: 'Color', filled: true, fillColor: kSurface2))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: plateC, decoration: const InputDecoration(labelText: 'Plate No', filled: true, fillColor: kSurface2))),
                ]),
                const SizedBox(height: 6),
                TextField(controller: phoneC, decoration: const InputDecoration(labelText: 'Phone Number', filled: true, fillColor: kSurface2)),
                const Divider(color: Colors.white12, height: 20),
                Text('ALL-TIME HISTORY (${driverRides.length} trips)', style: const TextStyle(color: kOrange, fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 6),
                ...driverRides.map((e) {
                  final r = e.value as Map;
                  final rt = (r['rating'] is num) ? (r['rating'] as num).toInt() : 0;
                  final rc = (r['ratingComment'] ?? '').toString().trim();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('• [${_fmt(r['timestamp'])}] ${r['pickupText'] ?? ''} → ${r['dropoffText'] ?? ''} (${r['fare'] ?? ''}) - ${r['status'] ?? ''}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                        if (rt > 0 || rc.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 10, top: 2),
                            child: Text(
                              '${rt > 0 ? "⭐ $rt/5" : ""}${rt > 0 && rc.isNotEmpty ? " — " : ""}${rc.isNotEmpty ? "\"$rc\"" : ""}',
                              style: const TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ]),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await _patch('drivers/$uid/profile', {'isVerified': false, 'pendingApproval': false});
                await _patch('drivers/$uid', {'isOnline': false});
                if (mounted) Navigator.pop(ctx);
              },
              child: const Text('SUSPEND', style: TextStyle(color: kRed)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kGreen),
              onPressed: () async {
                await _patch('drivers/$uid/profile', {
                  'isVerified': true,
                  'pendingApproval': false,
                  'vehicleType': vType,
                  'carModel': modelC.text.trim(),
                    'vehicleModel': modelC.text.trim(),
                    'vehicleChangeSubmitted': false,
                  'vehicleColor': colorC.text.trim(),
                  'plateNumber': plateC.text.trim(),
                  if (phoneC.text.trim().isNotEmpty) 'phoneNumber': phoneC.text.trim(),
                });
                final wasVerified = p['isVerified'] == true;
                final driverEmail = (d['email'] ?? p['email'] ?? '').toString().trim();
                final vehicleLabel = modelC.text.trim().isNotEmpty
                    ? modelC.text.trim()
                    : (vType == 'motorcycle' ? 'Motorcycle' : 'Car');
                if (!wasVerified && driverEmail.isNotEmpty) {
                  final sent = await _sendDriverWelcomeEmail(
                    driverEmail: driverEmail,
                    driverName: name,
                    vehicleType: vehicleLabel,
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          sent
                              ? 'Driver verified & welcome email sent!'
                              : 'Driver verified (welcome email failed).',
                        ),
                      ),
                    );
                  }
                }
                if (mounted) Navigator.pop(ctx);
              },
              child: const Text('SAVE & VERIFY', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  void _passengerDetailDialog(String? pId, Map<String, dynamic> activeRide) {
    final uRaw = (pId != null && _passengers[pId] is Map) ? _passengers[pId] as Map : {};
    final profile = (uRaw['profile'] is Map) ? uRaw['profile'] as Map : uRaw;
    final name = (profile['fullName'] ?? profile['name'] ?? activeRide['passengerName'] ?? 'Passenger').toString();
    final email = (profile['email'] ?? uRaw['email'] ?? pId ?? '—').toString();
    final phone = (profile['phoneNumber'] ?? profile['phone'] ?? activeRide['passengerPhone'] ?? 'No phone').toString();
    final photo = (profile['profileImageUrl'] ?? profile['photoUrl'] ?? '').toString();

    final pRides = _rides.entries
        .where((e) => e.value is Map && (pId != null ? (e.value as Map)['passengerId'] == pId : (e.value as Map)['passengerName'] == name))
        .toList()
      ..sort((a, b) => (((b.value as Map)['timestamp'] ?? 0) as num).compareTo(((a.value as Map)['timestamp'] ?? 0) as num));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: kOrange,
              backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
              child: photo.isEmpty ? const Icon(Icons.person, color: Colors.white) : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                  const Text('🟢 ON ACTIVE TRIP', style: TextStyle(fontSize: 11, color: kGreen, fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Phone: $phone\nEmail: $email', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: kOrange.withOpacity(0.5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('CURRENT TRIP RECORD', style: TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text('Pickup: ${activeRide["pickupText"] ?? "—"}', style: const TextStyle(fontSize: 12, color: Colors.white)),
                      Text('Dropoff: ${activeRide["dropoffText"] ?? "—"}', style: const TextStyle(fontSize: 12, color: Colors.white)),
                      Text('Fare: ${activeRide["fare"] ?? "—"}', style: const TextStyle(fontSize: 12, color: kGreen, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 24),
                Text('RIDE HISTORY (${pRides.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white70)),
                const SizedBox(height: 6),
                ...pRides.map((e) {
                  final r = e.value as Map;
                  final rt = (r['rating'] is num) ? (r['rating'] as num).toInt() : 0;
                  final rc = (r['ratingComment'] ?? '').toString().trim();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '• [${_fmt(r["timestamp"])}] ${r["pickupText"] ?? ""} → ${r["dropoffText"] ?? ""} (${r["fare"] ?? ""}) • Driver: ${_driverFullName(r)} - ${r["status"] ?? ""}',
                          style: const TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                        if (rt > 0 || rc.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 10, top: 2),
                            child: Text(
                              '${rt > 0 ? "⭐ $rt/5" : ""}${rt > 0 && rc.isNotEmpty ? " — " : ""}${rc.isNotEmpty ? "\"$rc\"" : ""}',
                              style: const TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CLOSE')),
        ],
      ),
    );
  }

  Widget _mapTab() {
    final List<Marker> markers = [];

    final Map<String, Map<String, dynamic>> activeDriverSos = {};
    final Set<String> activePassengerSosIds = {};
    final activeSosList = [];
    _sosAlerts.forEach((sKey, sVal) {
      if (sVal is! Map) return;
      if ((sVal['status'] ?? 'ACTIVE').toString().toUpperCase() != 'ACTIVE') return;
      final m = sVal.cast<String, dynamic>();
      activeSosList.add(m);
      final role = (m['role'] ?? '').toString().toLowerCase();
      final uid = (m['userId'] ?? '').toString().trim();
      if (role == 'driver' && uid.isNotEmpty) activeDriverSos[uid] = m;
      if (role == 'passenger' && uid.isNotEmpty) activePassengerSosIds.add(uid);
    });

    Widget sosAvatarMarker({
      required String photoUrl,
      required String badgeLabel,
      required IconData fallbackIcon,
      VoidCallback? onTap,
    }) {
      return GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: kRed,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: [BoxShadow(color: kRed.withOpacity(0.7), blurRadius: 8)],
              ),
              child: Text(
                badgeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: kRed, width: 3.5),
                color: kSurface,
                boxShadow: [BoxShadow(color: kRed.withOpacity(0.75), blurRadius: 12, spreadRadius: 2)],
              ),
              clipBehavior: Clip.antiAlias,
              child: photoUrl.isNotEmpty
                  ? Image.network(
                      photoUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Icon(fallbackIcon, color: Colors.white),
                    )
                  : Icon(fallbackIcon, color: Colors.white),
            ),
          ],
        ),
      );
    }

    final Set<String> plottedDriverSos = {};
    _drivers.forEach((uid, val) {
      if (val is! Map) return;
      final profile = (val['profile'] as Map?)?.cast<String, dynamic>() ?? {};
      if (val['isOnline'] != true || profile['isVerified'] != true) return;
      final lat = val['latitude'];
      final lng = val['longitude'];
      if (lat is num && lng is num) {
        final photo = (profile['profileImageUrl'] ?? '').toString().trim();
        final dMap = val.cast<String, dynamic>();
        final hasSos = activeDriverSos.containsKey(uid);
        if (hasSos) {
          plottedDriverSos.add(uid);
          final firstName = (profile['fullName'] ?? val['name'] ?? 'Driver').toString().split(' ').first;
          markers.add(Marker(
            point: LatLng(lat.toDouble(), lng.toDouble()),
            width: 96,
            height: 76,
            child: sosAvatarMarker(
              photoUrl: photo,
              badgeLabel: 'SOS • $firstName',
              fallbackIcon: Icons.directions_car,
              onTap: () {
                setState(() => _tab = 1);
                Future.microtask(() => _driverDetailDialog(uid, dMap));
              },
            ),
          ));
        } else {
          markers.add(Marker(
            point: LatLng(lat.toDouble(), lng.toDouble()),
            width: 50,
            height: 50,
            child: GestureDetector(
              onTap: () {
                setState(() => _tab = 1);
                Future.microtask(() => _driverDetailDialog(uid, dMap));
              },
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kGreen, width: 3), color: kSurface),
                clipBehavior: Clip.antiAlias,
                child: photo.isNotEmpty
                    ? Image.network(photo, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.directions_car, color: Colors.white))
                    : const Icon(Icons.directions_car, color: Colors.white),
              ),
            ),
          ));
        }
      }
    });

    _rides.forEach((rideId, rVal) {
      if (rVal is! Map || rVal['status'] != 'IN_PROGRESS') return;
      final hasRated = (num.tryParse((rVal['rating'] ?? '').toString()) ?? 0) > 0 || (rVal['ratingComment'] ?? '').toString().trim().isNotEmpty || rVal['passengerRated'] == true || rVal['rated'] == true;
      if (hasRated) return;
      final pId = rVal['passengerId']?.toString() ?? '';
      if (pId.isNotEmpty && activePassengerSosIds.contains(pId)) return;
      final dId = rVal['assignedDriverId']?.toString();
      final dObj = dId != null ? _drivers[dId] : null;
      final lat = (dObj is Map && dObj['latitude'] is num) ? dObj['latitude'] : rVal['pickupLat'];
      final lng = (dObj is Map && dObj['longitude'] is num) ? dObj['longitude'] : rVal['pickupLng'];
      if (lat is num && lng is num) {
        markers.add(Marker(
          point: LatLng(lat.toDouble() + 0.00035, lng.toDouble() + 0.00035),
          width: 90,
          height: 50,
          child: GestureDetector(
            onTap: () => _passengerDetailDialog(rVal['passengerId']?.toString(), rVal.cast<String, dynamic>()),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: kOrange, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    (rVal['passengerName'] ?? 'Passenger').toString().split(' ').first,
                    style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.person_pin_circle, color: kOrange, size: 30),
              ],
            ),
          ),
        ));
      }
    });

    LatLng mapCenter = const LatLng(-2.6833, 141.3000);
    double mapZoom = 14.0;
    bool centeredOnSos = false;

    for (final sVal in activeSosList) {
      final role = (sVal['role'] ?? 'user').toString().toLowerCase();
      final uid = (sVal['userId'] ?? '').toString().trim();
      final rideId = (sVal['rideId'] ?? '').toString().trim();
      final rideMap = (rideId.isNotEmpty && _rides[rideId] is Map) ? (_rides[rideId] as Map).cast<String, dynamic>() : null;

      double? sLat = (sVal['lat'] as num?)?.toDouble();
      double? sLng = (sVal['lng'] as num?)?.toDouble();

      if (role == 'driver' && uid.isNotEmpty && _drivers[uid] is Map) {
        final dObj = _drivers[uid] as Map;
        if (dObj['latitude'] is num && dObj['longitude'] is num) {
          sLat = (dObj['latitude'] as num).toDouble();
          sLng = (dObj['longitude'] as num).toDouble();
        }
      } else if (role == 'passenger' && (sLat == null || sLng == null || (sLat == 0 && sLng == 0)) && rideMap != null) {
        final dId = rideMap['assignedDriverId']?.toString();
        final dObj = dId != null ? _drivers[dId] : null;
        if (dObj is Map && dObj['latitude'] is num && dObj['longitude'] is num) {
          sLat = (dObj['latitude'] as num).toDouble();
          sLng = (dObj['longitude'] as num).toDouble();
        }
      }

      if (sLat == null || sLng == null || (sLat == 0 && sLng == 0)) continue;

      if (!centeredOnSos) {
        mapCenter = LatLng(sLat, sLng);
        mapZoom = 16.0;
        centeredOnSos = true;
      }

      if (role == 'driver' && plottedDriverSos.contains(uid)) continue;

      String photo = (sVal['userPhoto'] ?? '').toString().trim();
      if (photo.isEmpty && role == 'driver' && _drivers[uid] is Map) {
        final prof = (_drivers[uid] as Map)['profile'];
        if (prof is Map) photo = (prof['profileImageUrl'] ?? '').toString().trim();
      }
      if (photo.isEmpty && role == 'passenger' && rideMap != null) {
        photo = (rideMap['passengerPhoto'] ?? '').toString().trim();
      }

      final firstName = (sVal['userName'] ?? (role == 'driver' ? 'Driver' : 'Passenger')).toString().split(' ').first;
      markers.add(Marker(
        point: LatLng(sLat, sLng),
        width: 100,
        height: 76,
        child: sosAvatarMarker(
          photoUrl: photo,
          badgeLabel: 'SOS • $firstName',
          fallbackIcon: role == 'driver' ? Icons.directions_car : Icons.person,
          onTap: () {
            if (role == 'driver' && _drivers[uid] is Map) {
              setState(() => _tab = 1);
              Future.microtask(() => _driverDetailDialog(uid, (_drivers[uid] as Map).cast<String, dynamic>()));
            } else if (rideMap != null) {
              _passengerDetailDialog(uid.isNotEmpty ? uid : rideMap['passengerId']?.toString(), rideMap);
            }
          },
        ),
      ));
    }

    return FlutterMap(
      options: MapOptions(initialCenter: mapCenter, initialZoom: mapZoom),
      children: [
        TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.flising.admin'),
        MarkerLayer(markers: markers),
      ],
    );
  }

  Widget _ridesTab() {
    final list = _rides.entries.where((e) => e.value is Map).toList()
      ..sort((a, b) => (((b.value as Map)['timestamp'] ?? 0) as num).compareTo(((a.value as Map)['timestamp'] ?? 0) as num));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('TOTAL TRIP RECORDS: ${list.length}', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12)),
              if (list.isNotEmpty)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: kRed),
                  icon: const Icon(Icons.delete_sweep, color: Colors.white, size: 16),
                  label: const Text('WIPE ALL RIDES', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                  onPressed: () => _confirmAndDelete(
                    title: 'WIPE ALL RIDES',
                    targetName: 'all ${list.length} ride records',
                    onVerifiedDelete: _wipeAllRidesAndChats,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            itemBuilder: (ctx, i) {
              final id = list[i].key;
              final r = (list[i].value as Map).cast<String, dynamic>();
              final status = (r['status'] ?? '').toString();
              final live = ['PENDING', 'ACCEPTED', 'IN_PROGRESS'].contains(status);
              final pin = (r['deliveryPin'] ?? '').toString();
              final rating = (r['rating'] is num) ? (r['rating'] as num).toInt() : 0;
              final ratingComment = (r['ratingComment'] ?? '').toString().trim();
              return Card(
                color: kSurface,
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text('${r['pickupText'] ?? 'Pickup'} → ${r['dropoffText'] ?? 'Dropoff'} (${r['fare'] ?? ''})'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_fmt(r['timestamp'])} • $status • Driver: ${_driverFullName(r)} • Passenger: ${r['passengerName'] ?? '—'}${pin.isNotEmpty ? " • PIN: $pin" : ""}'),
                      if (rating > 0 || ratingComment.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${rating > 0 ? "⭐ $rating/5" : ""}${rating > 0 && ratingComment.isNotEmpty ? " — " : ""}${ratingComment.isNotEmpty ? "\"$ratingComment\"" : ""}',
                            style: const TextStyle(color: kOrange, fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (live)
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: kOrange),
                          onPressed: () => _patch('rides/$id', {'status': 'CANCELLED_BY_ADMIN'}),
                          child: const Text('END', style: TextStyle(color: Colors.white, fontSize: 11)),
                        ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: kRed),
                        onPressed: () => _confirmAndDelete(
                          title: 'DELETE RIDE RECORD',
                          targetName: '${r['pickupText'] ?? 'Ride'} → ${r['dropoffText'] ?? ''}',
                          onVerifiedDelete: () async {
                            await _deleteNode('rides/$id');
                            await _deleteNode('chats/$id');
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _passengerAvatar(Map<String, dynamic> u, String name, {double radius = 24}) {
    final url = (u['profileImageUrl'] ?? u['photoUrl'] ?? '').toString();
    final b64 = (u['profileImageBase64'] ?? '').toString();
    ImageProvider? img;
    if (b64.isNotEmpty) {
      try { img = MemoryImage(base64Decode(b64)); } catch (_) {}
    } else if (url.isNotEmpty) {
      img = NetworkImage(url);
    }
    return Container(
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kOrange, width: 2)),
      child: CircleAvatar(
        radius: radius, backgroundColor: kSurface2, backgroundImage: img,
        child: img == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : 'P', style: TextStyle(color: kOrange, fontWeight: FontWeight.bold, fontSize: radius * 0.8)) : null,
      ),
    );
  }

  Widget _usersTab() {
    final list = _passengers.entries.where((e) => e.value is Map).toList();
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: list.length,
      itemBuilder: (ctx, i) {
        final uid = list[i].key;
        final u = (list[i].value as Map).cast<String, dynamic>();
        final name = (u['fullName'] ?? u['name'] ?? u['displayName'] ?? 'Passenger').toString();
        final email = (u['email'] ?? uid).toString();
        final phone = (u['phoneNumber'] ?? u['phone'] ?? 'No phone').toString();
        final regDate = u['registeredAt'] != null ? _fmt(u['registeredAt']) : 'Registered Member';
        final pRides = _rides.entries.where((e) => e.value is Map && (e.value as Map)['passengerId'] == uid).toList()
          ..sort((a, b) => (((b.value as Map)['timestamp'] ?? 0) as num).compareTo(((a.value as Map)['timestamp'] ?? 0) as num));
        final completedCount = pRides.where((e) => (e.value as Map)['status'] == 'COMPLETED').length;

        void openModal() {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: kSurface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: kOrange.withOpacity(0.4))),
              title: Row(children: [
                _passengerAvatar(u, name, radius: 28),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: kGreen.withOpacity(0.18), borderRadius: BorderRadius.circular(6), border: Border.all(color: kGreen)),
                    child: const Text('VERIFIED PASSENGER', style: TextStyle(color: kGreen, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ])),
              ]),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: double.infinity, padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: kSurface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white10)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('REGISTRATION RECORD', style: TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Text('Full Name: $name', style: const TextStyle(color: Colors.white, fontSize: 13)),
                        const SizedBox(height: 4),
                        Text('Email: $email', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        const SizedBox(height: 4),
                        Text('Phone: $phone', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text('Joined: $regDate', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        const SizedBox(height: 4),
                        Text('Completed Rides: $completedCount / ${pRides.length} total', style: const TextStyle(color: kGreen, fontSize: 12, fontWeight: FontWeight.bold)),
                      ]),
                    ),
                    const Divider(color: Colors.white12, height: 20),
                    Text('RIDE HISTORY (${pRides.length})', style: const TextStyle(color: kOrange, fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    ...pRides.map((e) {
                      final r = e.value as Map;
                      final rt = (r['rating'] is num) ? (r['rating'] as num).toInt() : 0;
                      final rc = (r['ratingComment'] ?? '').toString().trim();
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: kSurface2, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white10)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Text(_fmt(r['timestamp']), style: const TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.bold)),
                            Text('${r['fare'] ?? 'K 0.00'} • ${r['status'] ?? ''}', style: const TextStyle(color: kGreen, fontSize: 11, fontWeight: FontWeight.bold)),
                          ]),
                          const SizedBox(height: 4),
                          Text('${r['pickupText'] ?? ''} → ${r['dropoffText'] ?? ''}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                          Text('Driver: ${_driverFullName(r)}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                          if (rt > 0 || rc.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${rt > 0 ? "⭐ $rt/5" : ""}${rt > 0 && rc.isNotEmpty ? " — " : ""}${rc.isNotEmpty ? "\"$rc\"" : ""}',
                                style: const TextStyle(color: kOrange, fontSize: 11, fontWeight: FontWeight.w500),
                              ),
                            ),
                        ]),
                      );
                    }),
                  ]),
                ),
              ),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CLOSE', style: TextStyle(color: kOrange, fontWeight: FontWeight.bold)))],
            ),
          );
        }

        return Card(
          color: kSurface, margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            onTap: openModal,
            leading: _passengerAvatar(u, name, radius: 22),
            title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('$email • $phone (${pRides.length} rides)'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: kOrange), onPressed: openModal, child: const Text('PROFILE', style: TextStyle(color: Colors.white, fontSize: 11))),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: kRed),
                onPressed: () => _confirmAndDelete(title: 'DELETE PASSENGER', targetName: name, onVerifiedDelete: () => _purgePassengerCompletely(uid)),
              ),
            ]),
          ),
        );
      },
    );
  }

  String _buildReceiptText(Map<String, dynamic> rec) {
    final ts = rec['timestamp'];
    final dt = ts is int
        ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(ts))
        : _fmt(ts);
    final gross = (rec['grossFares'] as num?)?.toDouble() ?? 0.0;
    final drvShare = (rec['driverShare'] as num?)?.toDouble() ?? (gross * 0.9);
    final comm = (rec['commissionDue'] as num?)?.toDouble() ?? (gross * 0.1);
    final note = (rec['note'] ?? '').toString().trim();
    final lines = <String>[
      '================================',
      '      FLISING TECHNOLOGIES      ',
      '   COMMISSION SETTLEMENT RECEIPT',
      '  Vanimo, West Sepik, PNG       ',
      '================================',
      'Receipt No : ${rec['receiptNo'] ?? ''}',
      'Date       : $dt',
      'Driver     : ${rec['driverName'] ?? ''}',
      if ((rec['driverPhone'] ?? '').toString().isNotEmpty)
        'Phone      : ${rec['driverPhone']}',
      '--------------------------------',
      'Trips      : ${rec['tripCount'] ?? 0} completed',
      'Gross Fares: K ${gross.toStringAsFixed(2)}',
      'Driver 90% : K ${drvShare.toStringAsFixed(2)}',
      'Flising 10%: K ${comm.toStringAsFixed(2)}',
      '--------------------------------',
      'Paid Via   : ${rec['paymentMethod'] ?? 'Cash'}',
      'Status     : PAID / SETTLED',
      if (note.isNotEmpty) 'Note       : $note',
      'Received By: ${rec['receivedBy'] ?? widget.adminEmail}',
      '================================',
      '   Thank you for driving with   ',
      '          Flising Ride!         ',
    ];
    return lines.join('\n');
  }

  Future<void> _sendReceiptWhatsApp(Map<String, dynamic> rec) async {
    final text = Uri.encodeComponent(_buildReceiptText(rec));
    var phone = (rec['driverPhone'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
    if (phone.length == 8 && (phone.startsWith('7') || phone.startsWith('8'))) {
      phone = '675$phone';
    }
    final url = phone.isNotEmpty
        ? Uri.parse('https://wa.me/$phone?text=$text')
        : Uri.parse('https://wa.me/?text=$text');
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  void _showReceiptDialog(Map<String, dynamic> rec) {
    final receiptText = _buildReceiptText(rec);
    final ts = rec['timestamp'];
    final dt = ts is int
        ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(ts))
        : _fmt(ts);
    final gross = (rec['grossFares'] as num?)?.toDouble() ?? 0.0;
    final drvShare = (rec['driverShare'] as num?)?.toDouble() ?? (gross * 0.9);
    final comm = (rec['commissionDue'] as num?)?.toDouble() ?? (gross * 0.1);
    final note = (rec['note'] ?? '').toString().trim();

    Widget row(String k, String v, {Color? col, bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Flexible(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: col ?? Colors.white,
                fontSize: bold ? 14 : 12,
                fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: kOrange, width: 1),
        ),
        title: Column(
          children: [
            const Text('FLISING TECHNOLOGIES', style: TextStyle(color: kOrange, fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            const Text('Commission Settlement Receipt', style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 4),
            Text(rec['receiptNo']?.toString() ?? '', style: const TextStyle(color: kGreen, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
        content: SingleChildScrollView(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: kSurface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                row('Date', dt),
                row('Driver', rec['driverName']?.toString() ?? '—'),
                if ((rec['driverPhone'] ?? '').toString().isNotEmpty)
                  row('Phone', rec['driverPhone'].toString()),
                const Divider(color: Colors.white12, height: 16),
                row('Completed Trips', '${rec['tripCount'] ?? 0}'),
                row('Gross Fares', 'K ${gross.toStringAsFixed(2)}'),
                row('Driver Kept (90%)', 'K ${drvShare.toStringAsFixed(2)}'),
                const Divider(color: Colors.white12, height: 16),
                row('Flising 10% Paid', 'K ${comm.toStringAsFixed(2)}', col: kGreen, bold: true),
                row('Method', rec['paymentMethod']?.toString() ?? 'Cash'),
                if (note.isNotEmpty) row('Note', note),
                row('Received By', rec['receivedBy']?.toString() ?? widget.adminEmail),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 16, color: Colors.white70),
            label: const Text('COPY', style: TextStyle(color: Colors.white)),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: receiptText));
              _snack('Receipt copied to clipboard!');
            },
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            icon: const Icon(Icons.chat, size: 16, color: Colors.white),
            label: const Text('WHATSAPP', style: TextStyle(color: Colors.white)),
            onPressed: () => _sendReceiptWhatsApp(rec),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CLOSE', style: TextStyle(color: kOrange)),
          ),
        ],
      ),
    );
  }

  void _confirmSettlement({
    required String driverId,
    required String driverName,
    required String driverPhone,
    required double gross,
    required List<String> ids,
  }) {
    String method = 'Cash';
    final noteCtrl = TextEditingController();
    bool saving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: kSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Colors.white12),
          ),
          title: const Text('Confirm Cash Settlement', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Driver: $driverName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 4),
                Text('Unsettled Trips: ${ids.length}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                Text('Gross Fares: K ${gross.toStringAsFixed(2)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: kSurface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: kGreen.withOpacity(0.5)),
                  ),
                  child: Text(
                    '10% Commission to Collect: K ${(gross * 0.1).toStringAsFixed(2)}',
                    style: const TextStyle(color: kGreen, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Payment Method', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: ['Cash', 'BSP Transfer'].map((m) {
                    final sel = method == m;
                    return ChoiceChip(
                      label: Text(m),
                      selected: sel,
                      selectedColor: kOrange,
                      labelStyle: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 12),
                      onSelected: (_) => setDlg(() => method = m),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Note (optional, e.g. Week 48 cash)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('CANCEL', style: TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kGreen),
              onPressed: saving
                  ? null
                  : () async {
                      setDlg(() => saving = true);
                      final now = DateTime.now();
                      final suffix = (now.millisecondsSinceEpoch % 10000).toString().padLeft(4, '0');
                      final receiptNo = 'FLS-${DateFormat('yyyyMMdd').format(now)}-$suffix';
                      final rec = <String, dynamic>{
                        'receiptNo': receiptNo,
                        'driverId': driverId,
                        'driverName': driverName,
                        'driverPhone': driverPhone,
                        'tripCount': ids.length,
                        'rideIds': ids,
                        'grossFares': double.parse(gross.toStringAsFixed(2)),
                        'driverShare': double.parse((gross * 0.9).toStringAsFixed(2)),
                        'commissionDue': double.parse((gross * 0.1).toStringAsFixed(2)),
                        'paymentMethod': method,
                        'note': noteCtrl.text.trim(),
                        'receivedBy': widget.adminEmail,
                        'timestamp': now.millisecondsSinceEpoch,
                      };
                      await http.patch(
                        Uri.parse('$kDbUrl/settlements/$receiptNo.json?auth=$_tok'),
                        body: jsonEncode(rec),
                      );
                      await Future.wait(ids.map((id) => http.patch(
                        Uri.parse('$kDbUrl/rides/$id.json?auth=$_tok'),
                        body: jsonEncode({
                          'payoutStatus': 'PAID',
                          'settlementId': receiptNo,
                          'settledAt': now.millisecondsSinceEpoch,
                        }),
                      )));
                      await _sync();
                      if (!mounted) return;
                      Navigator.pop(ctx);
                      _snack('Settled K ${(gross * 0.1).toStringAsFixed(2)} for $driverName!');
                      _showReceiptDialog(rec);
                    },
              child: Text(saving ? 'SAVING...' : 'CONFIRM & RECEIPT', style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _revTab() {
    final rList = _rides.values.whereType().toList();
    final p = _calcPeriods(rList);
    final Map<String, double> unsettled = {};
    final Map<String, List<String>> rideIds = {};
    final Map<String, bool> submittedMap = {};
    for (final e in _rides.entries) {
      if (e.value is! Map) continue;
      final r = e.value as Map;
      if (r['status'] == 'COMPLETED' && r['payoutStatus'] != 'PAID' && r['assignedDriverId'] != null) {
        final dId = r['assignedDriverId'].toString();
        unsettled[dId] = (unsettled[dId] ?? 0) + _fare(r['fare']);
        rideIds.putIfAbsent(dId, () => []).add(e.key);
        if (r['payoutStatus'] == 'PENDING_SETTLEMENT') submittedMap[dId] = true;
      }
    }

    final history = _settlements.values
        .whereType()
        .map((m) => m.cast<String, dynamic>())
        .toList()
      ..sort((a, b) => ((b['timestamp'] as num?) ?? 0).compareTo((a['timestamp'] as num?) ?? 0));

    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('PLATFORM EARNINGS BREAKDOWN', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
      const SizedBox(height: 10),
      _periodCard('TODAY', p['today']!),
      _periodCard('WEEKLY (LAST 7 DAYS)', p['w1']!),
      _periodCard('2 WEEKS (LAST 14 DAYS)', p['w2']!),
      _periodCard('MONTHLY (LAST 30 DAYS)', p['m1']!),
      _periodCard('ALL-TIME TOTAL', p['total']!),
      const SizedBox(height: 16),
      const Text('UNSETTLED DRIVER COMMISSIONS (10% CASH DUE)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
      const SizedBox(height: 8),
      if (unsettled.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('All driver commissions are settled.', style: TextStyle(color: Colors.white54, fontSize: 13)),
        ),
      ...unsettled.entries.map((e) {
        final prof = (_drivers[e.key] is Map && _drivers[e.key]['profile'] is Map)
            ? (_drivers[e.key]['profile'] as Map)
            : {};
        final dName = (prof['fullName'] ?? e.key).toString();
        final dPhone = (prof['phone'] ?? prof['phoneNumber'] ?? '').toString().trim();
        final isPending = submittedMap[e.key] == true;
        final comm = e.value * 0.1;
        final overCap = comm >= 50.0;
        final ids = rideIds[e.key] ?? [];
        return Card(
          color: kSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: overCap ? Colors.redAccent : (isPending ? kOrange : Colors.white10)),
          ),
          child: ListTile(
            title: Text(
              '$dName • ${ids.length} trips${isPending ? " (PENDING)" : ""}${overCap ? " ⚠️ OVER K50" : ""}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              'Gross: K ${e.value.toStringAsFixed(2)} | Driver 90%: K ${(e.value * 0.9).toStringAsFixed(2)}\nFlising 10% Due: K ${comm.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 12),
            ),
            isThreeLine: true,
            trailing: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: overCap ? Colors.redAccent : (isPending ? kGreen : kOrange)),
              onPressed: () => _confirmSettlement(
                driverId: e.key,
                driverName: dName,
                driverPhone: dPhone,
                gross: e.value,
                ids: ids,
              ),
              child: const Text('SETTLE', style: TextStyle(color: Colors.white)),
            ),
          ),
        );
      }),
      const SizedBox(height: 18),
      Text('SETTLEMENT RECEIPTS (${history.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
      const SizedBox(height: 8),
      if (history.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('No settlements recorded yet.', style: TextStyle(color: Colors.white54, fontSize: 13)),
        ),
      ...history.map((rec) {
        final ts = rec['timestamp'];
        final dt = ts is int
            ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(ts))
            : _fmt(ts);
        final comm = (rec['commissionDue'] as num?)?.toDouble() ?? 0.0;
        return Card(
          color: kSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Colors.white10),
          ),
          child: ListTile(
            leading: const Icon(Icons.receipt_long, color: kGreen),
            title: Text(
              '${rec['driverName'] ?? 'Driver'} • K ${comm.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              '${rec['receiptNo'] ?? ''} • ${rec['tripCount'] ?? 0} trips • ${rec['paymentMethod'] ?? 'Cash'}\n$dt',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right, color: Colors.white54),
            onTap: () => _showReceiptDialog(rec),
          ),
        );
      }),
    ]);
  }
}
