import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.black,
  ));
  runApp(const AntigravityApp());
}

class AntigravityApp extends StatelessWidget {
  const AntigravityApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Antigravity Live',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
      ),
      home: const LiveWebShell(),
    );
  }
}

class LiveWebShell extends StatefulWidget {
  const LiveWebShell({super.key});

  @override
  State<LiveWebShell> createState() => _LiveWebShellState();
}

class _LiveWebShellState extends State<LiveWebShell> with WidgetsBindingObserver {
  static const _targetUrl = 'https://dietpi-1.tailbd60f4.ts.net/';
  static const _tvChannel = MethodChannel('com.antigravity.live/tv');

  late final WebViewController _web;
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();

  bool _speechReady = false;
  bool _isListening = false;
  String _currentLang = 'ru-RU';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initTts();
    _initTvChannel();
    _initWebView();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tts.stop();
    _speech.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _stopListening(notifyJs: false);
      _tts.stop();
    }
  }

  Future<void> _initTts() async {
    await _tts.setSharedInstance(true);
    await _tts.setIosAudioCategory(
      IosTextToSpeechAudioCategory.playback,
      [
        IosTextToSpeechAudioCategoryOptions.allowBluetooth,
        IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
        IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
      ],
      IosTextToSpeechAudioMode.spokenAudio,
    );
    await _tts.awaitSpeakCompletion(false);
    await _tts.setSpeechRate(0.52);
    _tts.setCompletionHandler(() {
      _evalJs('window.onNativeTtsDone && window.onNativeTtsDone();');
    });
    _tts.setCancelHandler(() {
      _evalJs('window.onNativeTtsDone && window.onNativeTtsDone();');
    });
    _tts.setErrorHandler((_) {
      _evalJs('window.onNativeTtsDone && window.onNativeTtsDone();');
    });
  }

  void _initTvChannel() {
    _tvChannel.setMethodCallHandler((call) async {
      if (call.method == 'blue_down') {
        await _tts.stop();
        await _startListening(_currentLang);
        _evalJs('window.onTvBlueDown && window.onTvBlueDown();');
      } else if (call.method == 'blue_up') {
        await _stopListening(notifyJs: true);
        _evalJs('window.onTvBlueUp && window.onTvBlueUp();');
      } else if (call.method == 'back') {
        _evalJs('window.onTvBack && window.onTvBack();');
      }
    });
  }

  void _initWebView() {
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel(
        'NativeVoiceBridge',
        onMessageReceived: (JavaScriptMessage msg) async {
          try {
            final data = jsonDecode(msg.message) as Map<String, dynamic>;
            final action = data['action'] as String? ?? '';
            if (action == 'speak') {
              final text = (data['text'] as String? ?? '').trim();
              final lang = (data['lang'] as String? ?? 'ru-RU');
              _currentLang = lang;
              await _stopListening(notifyJs: false);
              if (text.isNotEmpty) {
                await _tts.setLanguage(lang);
                await _tts.speak(text);
              } else {
                _evalJs('window.onNativeTtsDone && window.onNativeTtsDone();');
              }
            } else if (action == 'stopSpeak') {
              await _tts.stop();
            } else if (action == 'startListen') {
              final lang = (data['lang'] as String? ?? 'ru-RU');
              _currentLang = lang;
              await _tts.stop();
              await _startListening(lang);
            } else if (action == 'stopListen') {
              await _stopListening(notifyJs: false);
            }
          } catch (_) {}
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => _injectBridge(),
        ),
      )
      ..loadRequest(Uri.parse(_targetUrl));
  }

  Future<void> _injectBridge() async {
    await _evalJs('''
      window.NativeVoice = {
        speak: function(text, lang) {
          NativeVoiceBridge.postMessage(JSON.stringify({ action: 'speak', text: text || '', lang: lang || 'ru-RU' }));
        },
        stopSpeak: function() {
          NativeVoiceBridge.postMessage(JSON.stringify({ action: 'stopSpeak' }));
        },
        startListen: function(lang) {
          NativeVoiceBridge.postMessage(JSON.stringify({ action: 'startListen', lang: lang || 'ru-RU' }));
        },
        stopListen: function() {
          NativeVoiceBridge.postMessage(JSON.stringify({ action: 'stopListen' }));
        }
      };
      if (typeof window.onNativeBridgeReady === 'function') window.onNativeBridgeReady();
    ''');
  }

  Future<void> _ensureSpeechReady() async {
    if (_speechReady) return;
    await [Permission.microphone, Permission.speech].request();
    _speechReady = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          _isListening = false;
          _evalJs('window.onNativeSpeechEnd && window.onNativeSpeechEnd();');
        }
      },
      onError: (err) {
        _isListening = false;
        _evalJs('window.onNativeSpeechError && window.onNativeSpeechError(${jsonEncode(err.errorMsg)});');
      },
    );
  }

  Future<void> _startListening(String lang) async {
    await _ensureSpeechReady();
    if (!_speechReady) {
      _evalJs('window.onNativeSpeechError && window.onNativeSpeechError("not-allowed");');
      return;
    }
    if (_isListening) return;
    _isListening = true;
    await _speech.listen(
      localeId: lang,
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        cancelOnError: false,
      ),
      onResult: (res) {
        final text = res.recognizedWords;
        final isFinal = res.finalResult;
        _evalJs('window.onNativeSpeechResult && window.onNativeSpeechResult(${jsonEncode(text)}, $isFinal);');
      },
    );
  }

  Future<void> _stopListening({bool notifyJs = true}) async {
    if (_isListening || _speech.isListening) {
      await _speech.stop();
    }
    _isListening = false;
    if (notifyJs) {
      _evalJs('window.onNativeSpeechEnd && window.onNativeSpeechEnd();');
    }
  }

  Future<void> _evalJs(String js) async {
    try {
      await _web.runJavaScript(js);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: false,
        bottom: false,
        child: WebViewWidget(controller: _web),
      ),
    );
  }
}
