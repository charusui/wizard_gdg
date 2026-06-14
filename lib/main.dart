import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_sound/flutter_sound.dart';

void main() {
  runApp(const WizardApp());
}

class WizardApp extends StatelessWidget {
  const WizardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData.dark(),
      home: const WizardHomeScreen(),
    );
  }
}

class WizardHomeScreen extends StatefulWidget {
  const WizardHomeScreen({super.key});

  @override
  State<WizardHomeScreen> createState() => _WizardHomeScreenState();
}

class _WizardHomeScreenState extends State<WizardHomeScreen> {
  // put your huggingface url here
  final String _wsUrl = 'wss://YOUR_HUGGINGFACE_URL_HERE/ws/gemini';

  WebSocketChannel? _channel;
  final AudioRecorder _recorder = AudioRecorder();
  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  StreamSubscription<Uint8List>? _micSubscription;

  bool _isConnected = false;
  String _status = "Offline";
  
  // Audio Carousel System State
  final List<int> _audioBuffer = [];
  bool _isPlayingChunk = false; 
  final int _chunkThreshold = 48000; 

  bool _isUserSpeaking = false; 
  bool _charonIsTalking = false; 
  bool _wizardTurnFinished = true;
  
  bool _isWaitingForResponse = false; 
  
  Timer? _silenceTimer;
  Timer? _thinkingTimeoutTimer; 

  final double _softwareGain = 3.0; 
  double _sensitivityThreshold = 0.04; 

  Uint8List _amplifyAudio(Uint8List data, double gain) {
    if (gain <= 1.0) {
      return data;
    }
    
    ByteData bd = ByteData.sublistView(data);
    Uint8List output = Uint8List(data.length);
    ByteData outBd = ByteData.view(output.buffer);
    
    for (int i = 0; i < bd.lengthInBytes - 1; i += 2) {
      int sample = bd.getInt16(i, Endian.little);
      int amplified = (sample * gain).round();
      
      if (amplified > 32767) {
        amplified = 32767;
      } else if (amplified < -32768) {
        amplified = -32768;
      }
      
      outBd.setInt16(i, amplified, Endian.little);
    }
    return output;
  }

  double _getRMSAmplitude(Uint8List data) {
    double sum = 0;
    ByteData bd = ByteData.sublistView(data);
    int count = bd.lengthInBytes ~/ 2;
    
    for (int i = 0; i < bd.lengthInBytes - 1; i += 2) {
      double sample = (bd.getInt16(i, Endian.little) / 32768.0);
      sum += sample * sample;
    }
    
    return sqrt(sum / count);
  }

  @override
  void initState() {
    super.initState();
    _player.openPlayer();
  }

  // Audio Playback Engine
  void _attemptPlayChunk() {
    if (_isPlayingChunk) {
      return; 
    }

    if (_audioBuffer.isEmpty) {
      if (_wizardTurnFinished) {
        _isWaitingForResponse = false; 
        
        if (mounted) {
          setState(() {
            _charonIsTalking = false;
            _status = "Listening...";
          });
        }
      }
      return;
    }

    if (_audioBuffer.length >= _chunkThreshold || _wizardTurnFinished) {
      _isPlayingChunk = true;

      if (mounted && !_charonIsTalking) {
        setState(() { 
          _charonIsTalking = true; 
          _status = "Speaking..."; 
        });
      }

      List<int> chunkToPlay = List.from(_audioBuffer);
      _audioBuffer.clear();

      _player.startPlayer(
        fromDataBuffer: Uint8List.fromList(chunkToPlay),
        codec: Codec.pcm16,
        sampleRate: 24000,
        numChannels: 1,
        whenFinished: () {
          _isPlayingChunk = false;
          if (mounted) {
             _attemptPlayChunk(); 
          }
        },
      ).catchError((e) {
        debugPrint("Playback Error: $e");
        _isPlayingChunk = false;
        if (mounted) {
           _attemptPlayChunk();
        }
      });
    }
  }

  // Microphone Processing Logic

  void _handleMicrophoneData(Uint8List rawData) {
    if (_charonIsTalking || _isWaitingForResponse) {
      return; 
    }

    Uint8List data = _amplifyAudio(rawData, _softwareGain);
    double energy = _getRMSAmplitude(data);

    if (energy > _sensitivityThreshold) {
      
      // Immediate trigger to cancel timers on energy threshold breach.
      _silenceTimer?.cancel();
      _thinkingTimeoutTimer?.cancel();

      if (!_isUserSpeaking) {
        if (mounted) {
          setState(() { 
            _isUserSpeaking = true; 
            _status = "Hearing input..."; 
          });
        }
      }
      
      _channel?.sink.add(data); 
      
    } else {
      
      if (_isUserSpeaking) {
        _channel?.sink.add(data); 
        
        if (_silenceTimer == null || !_silenceTimer!.isActive) {
          _silenceTimer = Timer(const Duration(milliseconds: 2000), () {
            
            _isWaitingForResponse = true; 
            _channel?.sink.add(jsonEncode({"type": "end_of_turn"}));
            
            if (mounted) {
              setState(() { 
                _isUserSpeaking = false; 
                _status = "Thinking..."; 
              });
            }

            _thinkingTimeoutTimer?.cancel();
            _thinkingTimeoutTimer = Timer(const Duration(seconds: 7), () {
              if (_audioBuffer.isEmpty && !_isPlayingChunk && mounted) {
                _wizardTurnFinished = true;
                _isWaitingForResponse = false; 
                setState(() { 
                  _charonIsTalking = false; 
                  _status = "Listening..."; 
                });
              }
            });
            
          });
        }
      }
    }
  }

  // WebSocket Connection Management

  Future<void> _connect() async {
    var status = await Permission.microphone.request();
    if (status != PermissionStatus.granted) {
      return;
    }

    try {
      if (_player.isPlaying) {
        await _player.stopPlayer();
      }
      
      await _recorder.stop();
      _micSubscription?.cancel();
      
      _audioBuffer.clear();
      _isPlayingChunk = false;
      _isWaitingForResponse = false; 
      
      _channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
      
      _channel!.stream.listen(
        (data) {
          try {
            String jsonString = data is Uint8List ? utf8.decode(data) : data.toString();
            final decoded = jsonDecode(jsonString);
            
            if (decoded.containsKey('serverContent')) {
              final modelTurn = decoded['serverContent']['modelTurn'];
              
              if (modelTurn != null && modelTurn['parts'] != null) {
                for (var part in modelTurn['parts']) {
                  if (part.containsKey('inlineData')) {
                    _wizardTurnFinished = false; 
                    _thinkingTimeoutTimer?.cancel(); 
                    
                    _audioBuffer.addAll(base64Decode(part['inlineData']['data']));
                    _attemptPlayChunk();
                  }
                }
              }
              
              if (decoded['serverContent']['turnComplete'] == true) {
                 _wizardTurnFinished = true;
                 _thinkingTimeoutTimer?.cancel(); 
                 _attemptPlayChunk();
              }
            }
          } catch (e) {
            debugPrint("JSON Parse Error: $e");
          }
        },
        onDone: () => _disconnect(),
        onError: (_) => _disconnect(),
      );

      final stream = await _recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: false,      
        noiseSuppress: false, 
        echoCancel: false,    
      ));
      _micSubscription = stream.listen(_handleMicrophoneData);

      if (mounted) {
        setState(() { 
          _isConnected = true; 
          _charonIsTalking = false; 
          _isUserSpeaking = false; 
          _status = "Listening..."; 
        });
      }
      
    } catch (e) {
      debugPrint("Connection failed: $e");
      _disconnect();
    }
  }

  Future<void> _disconnect() async {
    _thinkingTimeoutTimer?.cancel();
    _silenceTimer?.cancel();
    
    await _micSubscription?.cancel();
    await _recorder.stop();
    
    if (_player.isPlaying) {
      await _player.stopPlayer();
    }
    
    _channel?.sink.close();
    
    if (mounted) {
      setState(() { 
        _isConnected = false; 
        _isWaitingForResponse = false;
        _status = "Offline"; 
      });
    }
  }

  @override
  void dispose() {
    _thinkingTimeoutTimer?.cancel();
    _silenceTimer?.cancel();
    _player.closePlayer();
    _recorder.dispose();
    _disconnect();
    super.dispose();
  }

  Color _getStateColor() {
    if (!_isConnected) {
      return Colors.white24;
    }
    if (_charonIsTalking) {
      return Colors.blue.withOpacity(0.8);
    }
    if (_isUserSpeaking) {
      return Colors.green.withOpacity(0.8);
    }
    return Colors.deepPurple.withOpacity(0.8); 
  }

  IconData _getStateIcon() {
    if (!_isConnected) {
      return Icons.power_settings_new;
    }
    if (_charonIsTalking) {
      return Icons.auto_awesome;
    }
    if (_isUserSpeaking) {
      return Icons.graphic_eq;
    }
    return Icons.mic_none;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black, 
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: IconButton(
                  icon: Icon(_isConnected ? Icons.link_off : Icons.link),
                  color: _isConnected ? Colors.white38 : Colors.green.withOpacity(0.8),
                  onPressed: () => _isConnected ? _disconnect() : _connect(),
                  tooltip: _isConnected ? "Disconnect" : "Connect",
                ),
              ),
            ),

            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _getStateIcon(),
                  size: 48,
                  color: _getStateColor(),
                ),
                const SizedBox(height: 24),
                Text(
                  _status,
                  style: TextStyle(
                    fontSize: 16,
                    color: _getStateColor(),
                    letterSpacing: 2.0,
                    fontWeight: FontWeight.w300,
                  ),
                ),
              ],
            ),

            Padding(
              padding: const EdgeInsets.only(bottom: 40.0, left: 24.0, right: 24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "NOISE GATE: ${(_sensitivityThreshold * 100).toStringAsFixed(1)}",
                    style: const TextStyle(color: Colors.white38, fontSize: 10, letterSpacing: 1.5),
                  ),
                  Slider(
                    value: _sensitivityThreshold,
                    min: 0.01,
                    max: 0.50,
                    activeColor: Colors.white38,
                    inactiveColor: Colors.white10,
                    onChanged: (val) {
                      setState(() {
                        _sensitivityThreshold = val;
                      });
                    },
                  ),
                  const Text(
                    "Lower = More Sensitive (Hears distant voices)\nHigher = Less Sensitive (Ignores loud music)",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white24, fontSize: 10),
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}