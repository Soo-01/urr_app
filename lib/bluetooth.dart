import 'package:flutter/foundation.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:convert'; // 25.06.02 추가내용
import 'dart:async'; // 25.06.02 추가내용
import 'dart:math' as math;
import 'robot_protocol.dart';

class BluetoothService {
  static final BluetoothService _instance = BluetoothService._internal();
  factory BluetoothService() => _instance;

  final StreamController<String> _dataController =
      StreamController<String>.broadcast(); // 25.06.02 추가내용
  Stream<String> get dataStream => _dataController.stream; // 25.06.02 추가내용
  final StreamController<RobotTelemetryFrame> _telemetryController =
      StreamController<RobotTelemetryFrame>.broadcast();
  Stream<RobotTelemetryFrame> get telemetryStream =>
      _telemetryController.stream;

  BluetoothService._internal();

  final FlutterBluetoothSerial _bluetooth = FlutterBluetoothSerial.instance;
  BluetoothConnection? _connection;
  BluetoothDevice? connectedDevice;
  Timer? _developmentDummyTimer;
  double _developmentDummyPhase = 0;

  /// Debug builds can exercise ROM and training screens without hardware.
  /// Release builds never enable this fallback.
  bool get usesDevelopmentDummyData => kDebugMode && !isConnected();

  // 0903
  String _buf = '';
  VoidCallback? _onDisconnectedCb;

  Future<void> requestPermissions() async {
    final statuses = await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
      Permission.locationWhenInUse,
    ].request();

    if (statuses.values.any((status) => status != PermissionStatus.granted)) {
      throw Exception("Bluetooth permissions not granted");
    }
  }

  Future<List<BluetoothDevice>> getBondedDevices() async {
    return await _bluetooth.getBondedDevices();
  }

  Future<void> connect(
      BluetoothDevice device, VoidCallback onDisconnected) async {
    stopDevelopmentDummyTelemetry();
    if (_connection != null && _connection!.isConnected) {
      await _connection!.close();
    }

    _connection = await BluetoothConnection.toAddress(device.address);
    // initializeStream(); // Bluetooth 데이터 수신 스트림 초기화  // 25.06.17 추가내용
    connectedDevice = device;
    // ensureListening();                   // 250826 추가: 단일 구독 시작
    // debugPrint('Connected to ${device.name}');    // 0903

    // 0903
    // _connection!.input?.listen(null).onDone(() {
    // debugPrint('Disconnected from ${device.name}');
    // connectedDevice = null;
    // _connection = null;
    // onDisconnected(); // 연결 끊김 콜백 호출
    // });

    _onDisconnectedCb = onDisconnected;
    _rxSince = DateTime.now();
    initializeStream();
    debugPrint('Connected to ${device.name}');
  }

  Future<bool> sendBytes(Uint8List data) async {
    try {
      if (_connection != null && _connection!.isConnected) {
        _connection!.output.add(data);
        await _connection!.output.allSent;
        debugPrint('Data sent to ${connectedDevice?.name}');
        return true;
      } else {
        throw Exception('Bluetooth not connected');
      }
    } catch (e) {
      debugPrint("Send failed: $e");
      return false;
    }
  }

  // 25.06.02 추가내용
  Future<String?> receiveByte() async {
    try {
      if (_connection != null && _connection!.isConnected) {
        // 데이터가 들어올 때까지 첫 패킷을 기다림
        final data = await _connection!.input!.first;
        final received = utf8.decode(data, allowMalformed: true).trim();
        debugPrint('Data received from ${connectedDevice?.name}: $received');
        return received;
      } else {
        throw Exception('Bluetooth not connected');
      }
    } catch (e) {
      debugPrint("Receive failed: $e");
      return null;
    }
  }

  Future<void> disconnect() async {
    await _connection?.close();
    _connection = null;
    connectedDevice = null;
    debugPrint("Disconnected");
  }

  bool isConnected() {
    return _connection != null && _connection!.isConnected;
  }

  void startDevelopmentDummyTelemetry(String partCode) {
    if (!usesDevelopmentDummyData ||
        !RobotProtocol.knownParts.contains(partCode)) {
      return;
    }
    _developmentDummyTimer?.cancel();
    _developmentDummyPhase = 0;
    const jointIds = {
      'lShoulderEF': 0,
      'lShoulderRo': 1,
      'lElbow': 2,
      'lWrist': 3,
      'rShoulderEF': 0,
      'rShoulderRo': 1,
      'rElbow': 2,
      'rWrist': 3,
    };
    final jointId = jointIds[partCode]!;
    final arm = partCode.startsWith('l') ? 'LEFT' : 'RIGHT';

    _developmentDummyTimer =
        Timer.periodic(const Duration(milliseconds: 100), (_) {
      _developmentDummyPhase = (_developmentDummyPhase + 0.08) % (2 * math.pi);
      final uiDegrees = 45.0 + 45.0 * math.sin(_developmentDummyPhase);
      final motorDegrees = RobotProtocol.toMotorDegrees(partCode, uiDegrees);
      final motorVelocityDegrees = 36.0 * math.cos(_developmentDummyPhase);
      final motorVelocity = RobotProtocol.usesInvertedAngle(partCode)
          ? -motorVelocityDegrees
          : motorVelocityDegrees;
      _telemetryController.add(
        RobotTelemetryFrame(
          arm: arm,
          joints: [
            JointTelemetry(
              id: jointId,
              online: true,
              positionRad: motorDegrees * math.pi / 180.0,
              velocityRadPerSec: motorVelocity * math.pi / 180.0,
              commandedTorqueNm: 0.5,
              measuredTorqueNm: 0.8 + 0.2 * math.sin(_developmentDummyPhase),
            ),
          ],
          receivedAt: DateTime.now(),
        ),
      );
    });
    debugPrint('[DEV DUMMY] telemetry started for $partCode');
  }

  void stopDevelopmentDummyTelemetry() {
    _developmentDummyTimer?.cancel();
    _developmentDummyTimer = null;
  }

  Stream<BluetoothDiscoveryResult> startDiscovery() {
    return _bluetooth.startDiscovery();
  }

  void cancelDiscovery() {
    _bluetooth.cancelDiscovery();
  }

  // 디버그 빌드에서만: 받은 데이터를 1초마다 한 줄로 요약해 로그에 남긴다 (실기기 점검용).
  // 데이터가 끊기면 이 줄도 끊기므로, 로그만 보고 수신 상태를 판단할 수 있다.
  int _rxLines = 0;
  int _rxFrames = 0;
  String? _rxLastUnparsed;
  RobotTelemetryFrame? _rxLastFrame;
  DateTime _rxSince = DateTime.now();

  void _logReceived(String line, RobotTelemetryFrame? frame) {
    if (!kDebugMode) return;
    _rxLines++;
    if (frame != null) {
      _rxFrames++;
      _rxLastFrame = frame;
    } else {
      _rxLastUnparsed = line;
    }
    final now = DateTime.now();
    final elapsedMs = now.difference(_rxSince).inMilliseconds;
    if (elapsedMs < 1000) return;

    final joints = _rxLastFrame?.joints
            .map((j) =>
                'id${j.id}${j.online ? '' : '(off)'} ${j.positionDegrees.toStringAsFixed(1)}°'
                ' v${(j.velocityRadPerSec * 180 / math.pi).toStringAsFixed(1)}')
            .join(', ') ??
        '-';
    final unparsed = _rxLastUnparsed == null
        ? ''
        : ' | 해석 못 한 줄: ${_rxLastUnparsed!.length > 80 ? '${_rxLastUnparsed!.substring(0, 80)}…' : _rxLastUnparsed}';
    final perSec = 1000.0 / elapsedMs;
    debugPrint('[ROBOT RX] ${(_rxLines * perSec).toStringAsFixed(0)}줄/s, '
        'JSON ${(_rxFrames * perSec).toStringAsFixed(0)}/s | 모터각 $joints$unparsed');
    _rxLines = 0;
    _rxFrames = 0;
    _rxLastUnparsed = null;
    _rxSince = now;
  }

  // 0903
  void initializeStream() {
    // 단일 구독: input은 single-subscription stream
    _connection!.input!.listen(
      (Uint8List data) {
        // 바이트 → UTF-8 문자열로 누적
        _buf += utf8.decode(data, allowMalformed: true);

        // \n 기준으로 라인 분리해 String 스트림으로 push
        int idx;
        while ((idx = _buf.indexOf('\n')) != -1) {
          final line = _buf.substring(0, idx).trim();
          _buf = _buf.substring(idx + 1);
          if (line.isNotEmpty) {
            // debugPrint('[BluetoothService] line: $line');
            _dataController.add(line); // ← 앱의 dataStream 으로 전달 (예: "12.34")
            final telemetry = RobotTelemetryFrame.tryParse(line);
            if (telemetry != null) {
              _telemetryController.add(telemetry);
            }
            _logReceived(line, telemetry);
          }
        }
      },
      onDone: () {
        debugPrint('Disconnected from ${connectedDevice?.name}');
        connectedDevice = null;
        _connection = null;
        _onDisconnectedCb?.call(); // ← 화면 콜백 호출
      },
      onError: (e, st) {
        debugPrint('BT input error: $e');
      },
      cancelOnError: false,
    );
  }
}
