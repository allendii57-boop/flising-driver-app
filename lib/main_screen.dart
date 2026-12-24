import 'rate_and_hail_dialogs.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter/material.dart';
import 'driver_chat_screen.dart';
import 'driver_call_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:geolocator/geolocator.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'dart:async';

import 'live_map.dart';
import 'driver_profile.dart';
import 'earnings_tracker.dart';

class DriverMainScreen extends StatefulWidget {
  const DriverMainScreen({super.key});

  @override
  State<DriverMainScreen> createState() => _DriverMainScreenState();
}

class _DriverMainScreenState extends State<DriverMainScreen> {
  int selectedView = 1;
  bool _isOnline = false;
  bool _isToggleLoading = false;
  bool _isVerified = false;

  StreamSubscription<DatabaseEvent>? _rideSubscription;
  StreamSubscription<DatabaseEvent>? _incomingCallListener;
  bool _callScreenOpen = false;
  bool _isDelivery = false;
  bool _recipientPays = false;
  String _recipientName = '';
  String _recipientPhone = '';
  String _parcelNote = '';
  String _deliveryPin = '';
  StreamSubscription<DatabaseEvent>? _activeRideListener;
  bool _isRidePopupShowing = false;

  String? _activeRideId;
  String _activeRideStatus = 'IDLE';
  String _passengerPickup = "";
  String _passengerDropoff = "";

  // Passenger info for call/chat
  String? _passengerName;
  String? _passengerPhoto;

  Timer? _movementTimer;
  double _currentLat = -2.6741;
  double _currentLng = 141.3028;

  final Color flisingOrange = const Color(0xFFE9692C);
  final Color darkSurface = const Color(0xFF1C1C1E);
  final Color onlineGreen = const Color(0xFF4CAF50);
  final Color offlineRed = const Color(0xFFD32F2F);

  @override
  void initState() {
    super.initState();
    _restoreActiveRide();
    _saveFcmToken();
    _listenForRideRequests();
    _loadVerificationStatus();
  }

  @override
  Future<void> _loadDelivery(String rideId) async {
    try {
      final snap = await FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref('rides/$rideId').get().timeout(const Duration(seconds: 6));
      if (!mounted || snap.value == null) return;
      final d = snap.value as Map<dynamic, dynamic>;
      setState(() {
        _isDelivery = d['type'] == 'delivery';
        _recipientPays = d['payer'] == 'recipient';
        _recipientName = (d['recipientName'] ?? '').toString();
        _recipientPhone = (d['recipientPhone'] ?? '').toString();
        _parcelNote = (d['parcelNote'] ?? '').toString();
        _deliveryPin = (d['deliveryPin'] ?? '').toString();
      });
    } catch (_) {}
  }

  Future<void> _callRecipient() async {
    if (_recipientPhone.isEmpty) return;
    await launchUrl(Uri(scheme: 'tel', path: _recipientPhone),
        mode: LaunchMode.externalApplication);
  }

  StreamSubscription<Position>? _sosLocationSub;
  StreamSubscription<DatabaseEvent>? _sosStatusSub;

  void _stopLiveSosTracking() {
    _sosLocationSub?.cancel();
    _sosLocationSub = null;
    _sosStatusSub?.cancel();
    _sosStatusSub = null;
  }

  void _startLiveSosTracking(DatabaseReference alertRef) {
    _stopLiveSosTracking();
    _sosStatusSub = alertRef.child('status').onValue.listen((ev) {
      if (!mounted) {
        _stopLiveSosTracking();
        return;
      }
      final st = (ev.snapshot.value ?? '').toString().toUpperCase();
      if (st != 'ACTIVE') _stopLiveSosTracking();
    }, onError: (_) {});
    _sosLocationSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen((pos) {
      if (!mounted) {
        _stopLiveSosTracking();
        return;
      }
      alertRef.update({
        'lat': pos.latitude,
        'lng': pos.longitude,
        'lastUpdated': ServerValue.timestamp,
      }).catchError((_) {});
    }, onError: (_) {});
  }

  Future<void> _openDriverSosSheet() async {
    final db = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    );
    String policeNum = '112';
    String supportNum = '';
    try {
      final snap = await db.ref('settings/sos').get().timeout(const Duration(seconds: 2));
      if (snap.exists && snap.value is Map) {
        final m = snap.value as Map;
        final p = (m['policeNumber'] ?? '').toString().trim();
        final s = (m['supportNumber'] ?? '').toString().trim();
        if (p.isNotEmpty) policeNum = p;
        if (s.isNotEmpty) supportNum = s;
      }
    } catch (_) {}

    if (!mounted) return;
    bool sending = false;

    await showModalBottomSheet(
      context: context,
      backgroundColor: darkSurface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Color(0xFFD32F2F), size: 26),
                  SizedBox(width: 8),
                  Text('Driver Emergency SOS', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Send an urgent alert with your live GPS location to Flising Admin, or call emergency services immediately.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFD32F2F),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.campaign),
                label: Text(sending ? 'SENDING ALERT...' : 'SEND SOS ALERT TO FLISING ADMIN', style: const TextStyle(fontWeight: FontWeight.bold)),
                onPressed: sending
                    ? null
                    : () async {
                        setSheetState(() => sending = true);
                        try {
                          final user = FirebaseAuth.instance.currentUser;
                          String driverName = user?.displayName ?? user?.email ?? 'Driver';
                          String driverPhone = user?.phoneNumber ?? '';
                          String driverPhoto = user?.photoURL ?? '';
                          if (user != null) {
                            try {
                              final dSnap = await db.ref('drivers/${user.uid}').get().timeout(const Duration(seconds: 2));
                              if (dSnap.exists && dSnap.value is Map) {
                                final dm = dSnap.value as Map;
                                final prof = dm['profile'] is Map ? dm['profile'] as Map : {};
                                driverName = (prof['fullName'] ?? dm['name'] ?? driverName).toString();
                                driverPhone = (prof['phone'] ?? prof['phoneNumber'] ?? dm['phone'] ?? driverPhone).toString();
                                driverPhoto = (prof['profileImageUrl'] ?? dm['profileImageUrl'] ?? driverPhoto).toString();
                              }
                            } catch (_) {}
                          }
                          double lat = -2.6741;
                          double lng = 141.3028;
                          try {
                            final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high).timeout(const Duration(seconds: 3));
                            lat = pos.latitude;
                            lng = pos.longitude;
                          } catch (_) {
                            final last = await Geolocator.getLastKnownPosition();
                            if (last != null) {
                              lat = last.latitude;
                              lng = last.longitude;
                            }
                          }
                          final alertRef = db.ref('sos_alerts').push();
                          await alertRef.set({
                            'status': 'ACTIVE',
                            'role': 'driver',
                            'userId': user?.uid ?? '',
                            'userName': driverName,
                            'userPhone': driverPhone,
                            'userPhoto': driverPhoto,
                            'rideId': _activeRideId ?? '',
                            'otherPartyName': _passengerName ?? 'Passenger',
                            'lat': lat,
                            'lng': lng,
                            'timestamp': ServerValue.timestamp,
                          });
                          _startLiveSosTracking(alertRef);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                              content: Text('SOS Alert sent to Flising Admin with your GPS location.'),
                              backgroundColor: Color(0xFFD32F2F),
                            ));
                          }
                        } catch (e) {
                          setSheetState(() => sending = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not send SOS: $e')));
                          }
                        }
                      },
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.local_police, color: Colors.amberAccent),
                label: Text('Call Emergency / Police ($policeNum)'),
                onPressed: () => launchUrl(Uri.parse('tel:$policeNum')),
              ),
              if (supportNum.isNotEmpty) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: flisingOrange.withOpacity(0.6)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: Icon(Icons.support_agent, color: flisingOrange),
                  label: Text('Call Flising Support ($supportNum)'),
                  onPressed: () => launchUrl(Uri.parse('tel:$supportNum')),
                ),
              ],
              const SizedBox(height: 10),
              TextButton.icon(
                icon: const Icon(Icons.share_location, color: Colors.white70),
                label: const Text('Share Live Location via SMS', style: TextStyle(color: Colors.white70)),
                onPressed: () async {
                  double lat = -2.6741;
                  double lng = 141.3028;
                  try {
                    final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high).timeout(const Duration(seconds: 3));
                    lat = pos.latitude;
                    lng = pos.longitude;
                  } catch (_) {}
                  final msg = Uri.encodeComponent(
                    'SOS! Flising Driver needing help on trip with ${_passengerName ?? "Passenger"}. My live location: https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}',
                  );
                  launchUrl(Uri.parse('sms:?body=$msg'));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _restoreActiveRide() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final snap = await FirebaseDatabase.instanceFor(app: Firebase.app(), databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app').ref('rides').orderByChild('assignedDriverId').equalTo(uid).limitToLast(10).get();
    if (!mounted || snap.value == null) return;
    final rides = snap.value as Map<dynamic, dynamic>;
    String? bestId;
    Map? best;
    int bestTs = -1;
    for (final entry in rides.entries) {
      final r = entry.value;
      if (r is! Map) continue;
      if (r['status'] != 'ACCEPTED' && r['status'] != 'IN_PROGRESS') continue;
      final ts = r['timestamp'] is num ? (r['timestamp'] as num).toInt() : 0;
      if (ts > bestTs) { bestTs = ts; bestId = entry.key.toString(); best = r; }
    }
    for (final entry in rides.entries) {
      final r = entry.value;
      if (r is! Map) continue;
      if (r['status'] != 'ACCEPTED' && r['status'] != 'IN_PROGRESS') continue;
      final String id = entry.key.toString();
      if (id != bestId) {
        FirebaseDatabase.instanceFor(app: Firebase.app(), databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app').ref('rides/$id').update({'status': 'CANCELLED_SYSTEM_CLEANUP'});
      }
    }

    if (bestId == null || best == null) return;
    final String id = bestId!;
    final Map r = best!;
    setState(() {
      selectedView = 1;
      _activeRideId = id;
      _activeRideStatus = r['status'].toString();
      _passengerPickup = (r['pickupText'] ?? '').toString();
      _passengerDropoff = (r['dropoffText'] ?? '').toString();
      _passengerName = r['passengerName']?.toString();
      _passengerPhoto = r['passengerPhoto']?.toString();
    });
    _watchIncomingCall(id);
    _loadDelivery(id);
    _listenForCancellations(id);
  }

  Future<void> _finishWithoutPin() async {
    if (_activeRideId != null) {
      await FirebaseDatabase.instanceFor(app: Firebase.app(), databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app').ref('rides/$_activeRideId').update({'pinBypassed': true});
    }
    _updateMeter('COMPLETED');
  }

  void _askDeliveryPin() {
    final ctrl = TextEditingController();
    String? err;
    int tries = 0;
    showDialog(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (sCtx, setD) => AlertDialog(
          backgroundColor: darkSurface,
          title: const Text('Delivery PIN', style: TextStyle(color: Colors.white)),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 8),
            decoration: InputDecoration(
              hintText: 'Ask the recipient',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 14, letterSpacing: 0),
              errorText: err,
            ),
          ),
          actions: [
            if (tries >= 3)
              TextButton(
                onPressed: () { Navigator.pop(dCtx); _finishWithoutPin(); },
                child: const Text('FINISH WITHOUT PIN', style: TextStyle(color: Colors.redAccent)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('CANCEL'),
            ),
            TextButton(
              onPressed: () {
                if (_deliveryPin.isEmpty || ctrl.text.trim() == _deliveryPin) {
                  Navigator.pop(dCtx);
                  _updateMeter('COMPLETED');
                } else {
                  setD(() { tries++; err = tries >= 3 ? 'Still wrong. Call the sender for the PIN' : 'Wrong PIN, check with the recipient'; });
                }
              },
              child: const Text('CONFIRM'),
            ),
          ],
        ),
      ),
    );
  }

  void _watchIncomingCall(String rideId) {
    _incomingCallListener?.cancel();
    _callkitEventSub?.cancel();
    _incomingCallListener = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref('rides/$rideId/call').onValue.listen((event) {
      if (!event.snapshot.exists || !mounted || _callScreenOpen) return;
      final data = event.snapshot.value as Map<dynamic, dynamic>;
      if (_activeRideStatus == 'IN_PROGRESS' || data['status'] != 'CALLING') return;
      if (data['callerType'] != 'passenger') return;
      _callScreenOpen = true;
      Navigator.push(context, MaterialPageRoute(
        builder: (_) => DriverCallScreen(
          rideId: rideId,
          isIncoming: true,
          otherPersonName: _passengerName ?? 'Passenger',
          otherPersonPhoto: _passengerPhoto,
        ),
      )).then((_) => _callScreenOpen = false);
    });
  }

  void _stopWatchingIncomingCall() {
    _incomingCallListener?.cancel();
    _incomingCallListener = null;
  }

  void dispose() {
    _incomingCallListener?.cancel();
    _rideSubscription?.cancel();
    _activeRideListener?.cancel();
    _movementTimer?.cancel();
    super.dispose();
  }

  Future<void> _saveFcmToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) {
      await FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL:
            'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref('drivers/${user.uid}/fcmToken').set(token);
    }
  }

  StreamSubscription? _callkitEventSub;

  void _setupCallkitListener() {
    _callkitEventSub?.cancel();
    _callkitEventSub = FlutterCallkitIncoming.onEvent.listen((dynamic event) async {
      if (event == null) return;
      final eventStr = event.toString();

      if (eventStr.contains('Accept') || eventStr.contains('ACCEPT')) {
        try { await FlutterCallkitIncoming.endAllCalls(); } catch (_) {}
        Future.delayed(const Duration(milliseconds: 400), () {
          if (mounted) _checkPendingRidesNow();
        });
      } else if (eventStr.contains('Decline') || eventStr.contains('DECLINE')) {
        try { await FlutterCallkitIncoming.endAllCalls(); } catch (_) {}
        await _declinePendingRidesFromCallkit();
      }
    });
  }

  Future<void> _declinePendingRidesFromCallkit() async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;
    try {
      final dbRef = FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref();
      final snap = await dbRef.child('rides').orderByChild('assignedDriverId').equalTo(currentUser.uid).get();
      if (!snap.exists || snap.value == null) return;
      final rides = snap.value as Map<dynamic, dynamic>;
      for (final entry in rides.entries) {
        final rideId = entry.key.toString();
        final rideData = entry.value;
        if (rideData is Map && rideData['status'] == 'PENDING') {
          _handledRideIds.add(rideId);
          await dbRef.child('drivers/${currentUser.uid}/currentRideId').remove();
          await dbRef.child('rides/$rideId').update({'status': 'IGNORED'});
        }
      }
    } catch (_) {}
  }

  Future<void> _checkPendingRidesNow() async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null || !mounted) return;
    try {
      final snap = await FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref('rides').orderByChild('assignedDriverId').equalTo(currentUser.uid).get();

      if (!mounted || !snap.exists || snap.value == null) return;
      final rides = snap.value as Map<dynamic, dynamic>;
      rides.forEach((rideId, rideData) {
        if (rideData is Map &&
            rideData['status'] == 'PENDING' &&
            !_handledRideIds.contains(rideId) &&
            !_isRidePopupShowing &&
            _activeRideStatus == 'IDLE') {
          _showRideRequestPopup(rideId.toString(), rideData);
        }
      });
    } catch (_) {}
  }

  void _loadVerificationStatus() {
    _setupCallkitListener();
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final db = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    );
    db.ref('drivers/${user.uid}/profile/isVerified').onValue.listen((event) {
      if (mounted) {
        setState(() => _isVerified = (event.snapshot.value as bool?) ?? false);
      }
    });
    db.ref('drivers/${user.uid}/isOnline').onValue.listen((event) {
      if (mounted && event.snapshot.exists) {
        final onlineVal = (event.snapshot.value as bool?) ?? false;
        setState(() => _isOnline = onlineVal);
        if (onlineVal) {
          _checkPendingRidesNow();
        }
      }
    });
  }

  void _listenForRideRequests() {
    User? currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    DatabaseReference ridesRef = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL:
          'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref().child('rides');

    _rideSubscription = ridesRef
        .orderByChild('assignedDriverId')
        .equalTo(currentUser.uid)
        .onValue
        .listen((event) {
      if (!mounted) return;
      if (event.snapshot.exists && event.snapshot.value != null) {
        Map<dynamic, dynamic> rides =
            event.snapshot.value as Map<dynamic, dynamic>;
        rides.forEach((rideId, rideData) {
          if (rideData is Map &&
              rideData['status'] == 'PENDING' &&
              !_handledRideIds.contains(rideId) &&
              !_isRidePopupShowing &&
              _activeRideStatus == 'IDLE') {
            final ts = rideData['timestamp'];
            if (ts is num) {
              final ageSec = ((DateTime.now().millisecondsSinceEpoch - ts.toInt()) / 1000).round();
              if (ageSec > 35) {
                _handledRideIds.add(rideId.toString());
                return;
              }
            }
            _showRideRequestPopup(rideId.toString(), rideData);
          }
        });
      }
    });
  }

  final Set<String> _handledRideIds = {};

  void _showRideRequestPopup(String rideId, dynamic rideData) {
    _handledRideIds.add(rideId);
    _isRidePopupShowing = true;
    int timeLeft = 30;
    if (rideData is Map && rideData['timestamp'] is num) {
      final elapsed = ((DateTime.now().millisecondsSinceEpoch - (rideData['timestamp'] as num).toInt()) / 1000).round();
      timeLeft = (30 - elapsed).clamp(5, 30);
    }
    Timer? countdownTimer;
    StreamSubscription<DatabaseEvent>? cancelSub;
    BuildContext? activeDialogCtx;

    // Dismiss any CallKit screen now that the in-app popup is visible
    try { FlutterCallkitIncoming.endAllCalls(); } catch (_) {}

    String pickup = (rideData['type'] == 'delivery' ? '📦 DELIVERY • ' : '') + (rideData['pickupText'] ?? 'Unknown Pickup');
    String dropoff = rideData['dropoffText'] ?? 'Unknown Dropoff';
    String fare = rideData['fare'] ?? 'K 0.00';
    if (rideData['payer'] == 'recipient') fare = '$fare • recipient pays';

    cancelSub = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref('rides/$rideId/status').onValue.listen((event) {
      final st = event.snapshot.value?.toString() ?? '';
      if (st.isEmpty || st.startsWith('CANCELLED') || st == 'IGNORED' || st == 'TIMEOUT' || st == 'EXPIRED') {
        countdownTimer?.cancel();
        cancelSub?.cancel();
        try { FlutterCallkitIncoming.endAllCalls(); } catch (_) {}
        if (activeDialogCtx != null && mounted) {
          Navigator.of(activeDialogCtx!).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ride request was cancelled by passenger.'), backgroundColor: Colors.orange),
          );
        }
      }
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        activeDialogCtx = dialogContext;
        return StatefulBuilder(builder: (context, setStateDialog) {
          countdownTimer ??=
              Timer.periodic(const Duration(seconds: 1), (timer) {
            if (timeLeft > 0) {
              setStateDialog(() => timeLeft--);
            } else {
              timer.cancel();
              _handleRideAction(
                  rideId, 'IGNORED', dialogContext, pickup, dropoff);
            }
          });

          return AlertDialog(
            backgroundColor: darkSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: flisingOrange, width: 2),
            ),
            title: Text('NEW RIDE REQUEST',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: flisingOrange,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '00:${timeLeft.toString().padLeft(2, '0')}',
                  style: TextStyle(
                      color:
                          timeLeft <= 10 ? offlineRed : Colors.white,
                      fontSize: 45,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2),
                ),
                const SizedBox(height: 25),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(12)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Icon(Icons.my_location,
                            color: Colors.blueAccent, size: 18),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(pickup,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14)))
                      ]),
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child:
                              Divider(color: Colors.white24, height: 1)),
                      Row(children: [
                        Icon(Icons.location_on,
                            color: flisingOrange, size: 18),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(dropoff,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14)))
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text('Est. Fare: $fare',
                    style: TextStyle(
                        color: onlineGreen,
                        fontSize: 20,
                        fontWeight: FontWeight.bold)),
              ],
            ),
            actionsAlignment: MainAxisAlignment.spaceEvenly,
            actions: [
              OutlinedButton(
                onPressed: () {
                  countdownTimer?.cancel();
                  _handleRideAction(
                      rideId, 'IGNORED', dialogContext, pickup, dropoff);
                },
                style: OutlinedButton.styleFrom(
                    side: BorderSide(color: offlineRed),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    minimumSize: const Size(100, 45)),
                child: Text('IGNORE',
                    style: TextStyle(
                        color: offlineRed,
                        fontWeight: FontWeight.bold)),
              ),
              ElevatedButton(
                onPressed: () {
                  countdownTimer?.cancel();
                  _handleRideAction(
                      rideId, 'ACCEPTED', dialogContext, pickup, dropoff);
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: flisingOrange,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    minimumSize: const Size(100, 45)),
                child: const Text('ACCEPT',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          );
        });
      },
    ).then((_) {
      countdownTimer?.cancel();
      cancelSub?.cancel();
      _isRidePopupShowing = false;
    });
  }

  void _handleRideAction(
    String rideId,
    String action,
    BuildContext dialogContext,
    String pickup,
    String dropoff,
  ) async {
    try { FlutterCallkitIncoming.endAllCalls(); } catch (_) {}
    if (Navigator.canPop(dialogContext)) {
      Navigator.pop(dialogContext);
    }

    User? currentUser = FirebaseAuth.instance.currentUser;
    final dbRef = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL:
          'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref();

    if (action == 'IGNORED') {
      await dbRef
          .child('drivers/${currentUser?.uid}/currentRideId')
          .remove();
      await dbRef.child('rides/$rideId').update({'status': 'IGNORED'});
    } else if (action == 'ACCEPTED') {
      final preSnap = await dbRef.child('rides/$rideId').get();
      if (!preSnap.exists || preSnap.value is! Map) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ride request expired or was removed.'), backgroundColor: Colors.orange),
          );
        }
        return;
      }
      final preMap = preSnap.value as Map;
      final liveStatus = (preMap['status'] ?? '').toString();
      if (liveStatus != 'PENDING') {
        await dbRef.child('drivers/${currentUser?.uid}/currentRideId').remove();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ride is no longer available ($liveStatus).'), backgroundColor: Colors.orange),
          );
        }
        return;
      }
      String drvName = currentUser?.displayName ?? 'Flising Driver';
      String? drvPhoto;
      String? drvCarModel;
      String? drvPlate;
      try {
        final pSnap = await dbRef.child('drivers/${currentUser?.uid}/profile').get();
        if (pSnap.exists && pSnap.value is Map) {
          final pMap = pSnap.value as Map;
          if (pMap['fullName'] != null && pMap['fullName'].toString().trim().isNotEmpty) {
            drvName = pMap['fullName'].toString().trim();
          }
          drvPhoto = pMap['profileImageUrl']?.toString();
          drvCarModel = pMap['carModel']?.toString();
          drvPlate = pMap['plateNumber']?.toString();
        }
      } catch (_) {}
      final drvFirst = drvName.split(' ').first;
      await dbRef.child('rides/$rideId').update({
        'status': 'ACCEPTED',
        'driverName': drvName,
        'driverFirstName': drvFirst,
        'if_photo': drvPhoto,
        if (drvPhoto != null) 'driverPhoto': drvPhoto,
        if (drvCarModel != null) 'carModel': drvCarModel,
        if (drvPlate != null) 'plateNumber': drvPlate,
      });

      // Try to fetch passenger display info
      String? passengerName;
      String? passengerPhoto;
      try {
        final rideSnap = await dbRef.child('rides/$rideId').get();
        if (rideSnap.value != null) {
          final rideMap = rideSnap.value as Map<dynamic, dynamic>;
          passengerName = rideMap['passengerName'];
          passengerPhoto = rideMap['passengerPhoto'];
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        selectedView = 1;
        _activeRideId = rideId; _watchIncomingCall(rideId); _loadDelivery(rideId);
        _activeRideStatus = 'ACCEPTED';
        _passengerPickup = pickup;
        _passengerDropoff = dropoff;
        _passengerName = passengerName;
        _passengerPhoto = passengerPhoto;
      });
      _listenForCancellations(rideId);
    }
  }

  Future<void> _navigateToPickup(String rideId) async {
    final snap = await FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL:
          'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref('rides/$rideId').get();
    if (snap.value == null) return;
    final data = snap.value as Map<dynamic, dynamic>;
    final lat = data['pickupLat'];
    final lng = data['pickupLng'];
    if (lat == null || lng == null) return;
    final url = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
    if (await canLaunchUrl(url)) {
      await launchUrl(url);
    } else {
      final fallback = Uri.parse(
          'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
      await launchUrl(fallback, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _navigateToDropoff(String rideId) async {
    try {
      final snap = await FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL:
            'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref('rides/$rideId').get().timeout(const Duration(seconds: 6));
      if (snap.value == null) return;
      final data = snap.value as Map<dynamic, dynamic>;
      final lat = data['dropoffLat'];
      final lng = data['dropoffLng'];
      if (lat == null || lng == null) return;
      final url = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
      if (await canLaunchUrl(url)) {
        await launchUrl(url);
      } else {
        final fallback = Uri.parse(
            'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
        await launchUrl(fallback, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  void _listenForCancellations(String rideId) {
    _activeRideListener?.cancel();
    _activeRideListener = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL:
          'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref().child('rides/$rideId').onValue.listen((event) {
      if (!mounted) return;
      if (!event.snapshot.exists || event.snapshot.value == null) {
        setState(() {
          _activeRideId = null; _stopWatchingIncomingCall(); _isDelivery = false;
          _activeRideStatus = 'IDLE';
          _passengerName = null;
          _passengerPhoto = null;
        });
        _activeRideListener?.cancel();
        return;
      }
      if (event.snapshot.exists) {
        final data = event.snapshot.value as Map<dynamic, dynamic>;
        final st = (data['status'] ?? '').toString();
        if (st == 'COMPLETED' || st == 'RATED' || st == 'CANCELLED_SYSTEM_CLEANUP') {
          setState(() {
            _activeRideId = null; _stopWatchingIncomingCall(); _isDelivery = false;
            _activeRideStatus = 'IDLE';
            _passengerName = null;
            _passengerPhoto = null;
          });
          _activeRideListener?.cancel();
          User? currentUser = FirebaseAuth.instance.currentUser;
          FirebaseDatabase.instanceFor(
            app: Firebase.app(),
            databaseURL:
                'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
          ).ref().child('drivers/${currentUser?.uid}/currentRideId').remove();
          return;
        }
        if (st == 'CANCELLED' || st == 'CANCELLED_BY_PASSENGER' || st == 'TIMEOUT' || st == 'EXPIRED' || st == 'IGNORED') {
          setState(() {
            _activeRideId = null; _stopWatchingIncomingCall(); _isDelivery = false;
            _activeRideStatus = 'IDLE';
            _passengerName = null;
            _passengerPhoto = null;
          });
          _activeRideListener?.cancel();

          User? currentUser = FirebaseAuth.instance.currentUser;
          FirebaseDatabase.instanceFor(
            app: Firebase.app(),
            databaseURL:
                'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
          ).ref().child('drivers/${currentUser?.uid}/currentRideId').remove();

          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: darkSurface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: offlineRed, width: 2)),
              title: Text("RIDE CANCELLED",
                  style: TextStyle(
                      color: offlineRed,
                      fontWeight: FontWeight.bold)),
              content: const Text(
                  "The passenger has cancelled the ride request.",
                  style: TextStyle(color: Colors.white70)),
              actions: [
                ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: offlineRed),
                    child: const Text("OK",
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold)))
              ],
            ),
          );
        }
      }
    });
  }

  void _updateMeter(String newStatus) async {
    final rideId = _activeRideId;
    if (rideId == null) return;
    User? currentUser = FirebaseAuth.instance.currentUser;
    final dbRef = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL:
          'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
    ).ref();

    if (newStatus == 'COMPLETED') {
      _activeRideListener?.cancel();
      _activeRideListener = null;
      _stopWatchingIncomingCall();
      if (mounted) {
        setState(() {
          _activeRideId = null;
          _isDelivery = false;
          _activeRideStatus = 'IDLE';
          _passengerName = null;
          _passengerPhoto = null;
        });
      }
      try {
        await dbRef.child('rides/$rideId').update({'status': 'COMPLETED'}).timeout(const Duration(seconds: 8));
        if (currentUser != null) {
          await dbRef.child('drivers/${currentUser.uid}/currentRideId').remove().timeout(const Duration(seconds: 8));
        }
      } catch (_) {}
      return;
    }

    if (mounted) {
      setState(() {
        _activeRideStatus = newStatus;
        if (newStatus == 'IN_PROGRESS') _stopWatchingIncomingCall();
      });
    }
    try {
      await dbRef.child('rides/$rideId').update({'status': newStatus}).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  void _toggleStatus() async {
    setState(() => _isToggleLoading = true);
    User? currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    try {
      bool newStatus = !_isOnline;
      Map<String, dynamic> updatePayload = {
        'isOnline': newStatus,
        'lastUpdated': ServerValue.timestamp,
      };

      if (newStatus == true) {
        try {
          final pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                  accuracy: LocationAccuracy.high));
          _currentLat = pos.latitude;
          _currentLng = pos.longitude;
        } catch (_) {}
        updatePayload['latitude'] = _currentLat;
        updatePayload['longitude'] = _currentLng;
      } else {
        updatePayload['latitude'] = null;
        updatePayload['longitude'] = null;
        updatePayload['currentRideId'] = null;
      }

      final driverRef = FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL:
            'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref().child('drivers/${currentUser.uid}');

      if (newStatus == true) {
        await driverRef.onDisconnect().update({
          'isOnline': false,
          'latitude': null,
          'longitude': null,
          'lastUpdated': ServerValue.timestamp,
        });
      } else {
        await driverRef.onDisconnect().cancel();
      }

      await driverRef.update(updatePayload);

      if (!mounted) return;
      setState(() {
        _isOnline = newStatus;
        _isToggleLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isToggleLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          IndexedStack(
            index: selectedView,
            children: const [
              EarningsTracker(),
              LiveMap(),
              DriverProfile(),
            ],
          ),

          if (_activeRideStatus == 'IDLE')
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 16.0),
                      child: ElevatedButton(
                        onPressed: _isToggleLoading || !_isVerified
                            ? null
                            : _toggleStatus,
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              _isOnline ? onlineGreen : offlineRed,
                          disabledBackgroundColor: _isOnline
                              ? onlineGreen.withOpacity(0.6)
                              : offlineRed.withOpacity(0.6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 40, vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30)),
                          elevation: 8,
                          shadowColor: Colors.black.withOpacity(0.5),
                        ),
                        child: _isToggleLoading
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 3))
                            : Text(
                                _isOnline ? 'ONLINE' : 'OFFLINE',
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                    letterSpacing: 1.5),
                              ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (selectedView == 1) Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => showFlisingRateCard(context),
                          icon: Icon(Icons.receipt_long, color: flisingOrange, size: 16),
                          label: const Text('Rate Card', style: TextStyle(color: Colors.white, fontSize: 12)),
                          style: ElevatedButton.styleFrom(backgroundColor: darkSurface),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: () {
                            if (!_isOnline) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Please go ONLINE first to start a Street Hail.'),
                                  backgroundColor: Colors.orange,
                                ),
                              );
                              return;
                            }
                            showFlisingStreetHail(
                            context: context,
                            onRideStarted: (rId, pName, dName) {
                              setState(() {
                                selectedView = 1;
                                _activeRideId = rId;
                                _activeRideStatus = 'IN_PROGRESS';
                                _passengerName = pName;
                                _passengerPhoto = null;
                                _passengerPickup = 'Street Hail (Current GPS)';
                                _passengerDropoff = dName;
                                _isDelivery = false;
                              });
                              _listenForCancellations(rId);
                              },
                            );
                          },
                          icon: Icon(Icons.hail, color: onlineGreen, size: 16),
                          label: const Text('Street Hail', style: TextStyle(color: Colors.white, fontSize: 12)),
                          style: ElevatedButton.styleFrom(backgroundColor: darkSurface),
                        ),
                      ],
                    ),
                    if (!_isVerified)
                      Container(
                        width: double.infinity,
                        color: const Color(0xFFB71C1C),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        child: const Text(
                          'Please go to the "Verification Portal" on your profile and complete verification in order to go online and accept rides.',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
              ),
            ),

          if (_activeRideStatus != 'IDLE')
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.48,
                  ),
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    decoration: BoxDecoration(
                      color: darkSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: flisingOrange, width: 1.5),
                      boxShadow: [
                        BoxShadow(
                            color: flisingOrange.withOpacity(0.15),
                            blurRadius: 16,
                            spreadRadius: 1)
                      ],
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: flisingOrange.withOpacity(0.2),
                                backgroundImage: _passengerPhoto != null
                                    ? NetworkImage(_passengerPhoto!)
                                    : null,
                                child: _passengerPhoto == null
                                    ? Icon(Icons.person, color: flisingOrange, size: 20)
                                    : null,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_isDelivery ? "Delivery Sender" : "Passenger",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11)),
                                    Text(
                                      _passengerName ?? "Flising User",
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_activeRideStatus == 'IN_PROGRESS') ...[
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: _openDriverSosSheet,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFD32F2F),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.warning_amber_rounded, color: Colors.white, size: 14),
                                        SizedBox(width: 4),
                                        Text("SOS", style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (_activeRideStatus == 'ACCEPTED') ...[
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () {
                                      if (_activeRideId == null) return;
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => DriverChatScreen(
                                            rideId: _activeRideId!,
                                            otherPersonName: _passengerName ?? 'Passenger',
                                            otherPersonPhoto: _passengerPhoto,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 7),
                                      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(10)),
                                      child: const Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.chat, color: Colors.white, size: 15),
                                          SizedBox(width: 6),
                                          Text("Chat", style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () {
                                      if (_activeRideId == null) return;
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => DriverCallScreen(
                                            rideId: _activeRideId!,
                                            otherPersonName: _passengerName ?? 'Passenger',
                                            otherPersonPhoto: _passengerPhoto,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 7),
                                      decoration: BoxDecoration(color: onlineGreen.withOpacity(0.2), borderRadius: BorderRadius.circular(10)),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.phone, color: onlineGreen, size: 15),
                                          const SizedBox(width: 6),
                                          Text("Call", style: TextStyle(color: onlineGreen, fontSize: 12, fontWeight: FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ] else ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(10)),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_outline, color: Colors.white54, size: 13),
                                      SizedBox(width: 4),
                                      Text("Calls locked on trip", style: TextStyle(color: Colors.white54, fontSize: 11)),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                                color: Colors.black,
                                borderRadius: BorderRadius.circular(10)),
                            child: Column(
                              children: [
                                Row(children: [
                                  const Icon(Icons.my_location,
                                      color: Colors.blueAccent, size: 14),
                                  const SizedBox(width: 8),
                                  Expanded(
                                      child: Text(_passengerPickup,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12)))
                                ]),
                                const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 5),
                                    child: Divider(color: Colors.white24, height: 1)),
                                Row(children: [
                                  Icon(Icons.location_on,
                                      color: flisingOrange, size: 14),
                                  const SizedBox(width: 8),
                                  Expanded(
                                      child: Text(_passengerDropoff,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12)))
                                ]),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                    if (_isDelivery)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: flisingOrange.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: flisingOrange.withOpacity(0.5)),
                        ),
                        child: Row(children: [
                          const Icon(Icons.inventory_2, color: Colors.white70),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Deliver to $_recipientName',
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                if (_parcelNote.isNotEmpty)
                                  Text(_parcelNote,
                                      style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                Text(_recipientPays ? 'Collect fare from RECIPIENT' : 'Collect fare from SENDER',
                                    style: TextStyle(color: flisingOrange, fontSize: 12, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _callRecipient,
                            icon: const Icon(Icons.phone, color: Colors.greenAccent),
                          ),
                        ]),
                      ),
                    if (_activeRideStatus == 'ACCEPTED' || _activeRideStatus == 'IN_PROGRESS')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => _activeRideStatus == 'ACCEPTED'
                                ? _navigateToPickup(_activeRideId!)
                                : _navigateToDropoff(_activeRideId!),
                            icon: const Icon(Icons.navigation, color: Colors.blueAccent),
                            label: Text(
                                _activeRideStatus == 'ACCEPTED' ? 'NAVIGATE TO PICKUP' : 'NAVIGATE TO DROPOFF',
                                style: const TextStyle(color: Colors.blueAccent, fontWeight: FontWeight.bold, letterSpacing: 1.0)),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.blueAccent),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          if (_activeRideStatus == 'ACCEPTED') {
                            _updateMeter('IN_PROGRESS');
                            _navigateToDropoff(_activeRideId!);
                          } else if (_activeRideStatus == 'IN_PROGRESS') {
                            _updateMeter('COMPLETED');
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              _activeRideStatus == 'ACCEPTED'
                                  ? flisingOrange
                                  : onlineGreen,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                        child: Text(
                          _activeRideStatus == 'ACCEPTED'
                              ? (_isDelivery ? 'PARCEL PICKED UP' : 'PICKUP PASSENGER')
                              : (_isDelivery ? 'COMPLETE DELIVERY & COLLECT FARE' : 'END RIDE & COLLECT FARE'),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              letterSpacing: 0.8),
                        ),
                      ),
                    ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: _activeRideStatus == 'IDLE'
          ? Container(
              decoration: const BoxDecoration(
                  border: Border(
                      top: BorderSide(
                          color: Colors.white10, width: 1))),
              child: BottomNavigationBar(
                backgroundColor: Colors.black,
                selectedItemColor: flisingOrange,
                unselectedItemColor: Colors.white54,
                currentIndex: selectedView,
                onTap: (index) =>
                    setState(() => selectedView = index),
                type: BottomNavigationBarType.fixed,
                items: const [
                  BottomNavigationBarItem(
                      icon: Icon(
                          Icons.account_balance_wallet_outlined),
                      activeIcon:
                          Icon(Icons.account_balance_wallet),
                      label: 'Earnings'),
                  BottomNavigationBarItem(
                      icon: Icon(Icons.map_outlined),
                      activeIcon: Icon(Icons.map),
                      label: 'Live Map'),
                  BottomNavigationBarItem(
                      icon: Icon(Icons.person_outline),
                      activeIcon: Icon(Icons.person),
                      label: 'Profile'),
                ],
              ),
            )
          : null,
    );
  }
}
