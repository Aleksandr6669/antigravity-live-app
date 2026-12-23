import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:webview_flutter/webview_flutter.dart';

String kBaseUrl = 'https://dietpi-1.tailbd60f4.ts.net';
const String kLanFallbackUrl = 'http://192.168.31.78:8765';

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
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF4F9CFF),
          secondary: Color(0xFF7BE0FF),
          surface: Color(0xFF0B0C10),
        ),
      ),
      home: const NativeChatScreen(),
    );
  }
}

class ModelCategory {
  final String name;
  final List<ModelLevel> levels;
  const ModelCategory(this.name, this.levels);
}

class ModelLevel {
  final String label;
  final String model;
  final String shortName;
  const ModelLevel(this.label, this.model, this.shortName);
}

const List<ModelCategory> kModelCatalog = [
  ModelCategory('Gemini Hydrogen', [
    ModelLevel('Low', 'Gemini Hydrogen (Low)', 'Hydrogen Low'),
    ModelLevel('Medium', 'Gemini Hydrogen (Medium)', 'Hydrogen Medium'),
    ModelLevel('High', 'Gemini Hydrogen (High)', 'Hydrogen High'),
    ModelLevel('XHigh', 'Gemini Hydrogen (XHigh)', 'Hydrogen XHigh'),
  ]),
  ModelCategory('Gemini Neon', [
    ModelLevel('Low', 'Gemini Neon (Low)', 'Neon Low'),
    ModelLevel('Medium', 'Gemini Neon (Medium)', 'Neon Medium'),
    ModelLevel('High', 'Gemini Neon (High)', 'Neon High'),
    ModelLevel('XHigh', 'Gemini Neon (XHigh)', 'Neon XHigh'),
  ]),
  ModelCategory('Gemini Helium', [
    ModelLevel('Low', 'Gemini Helium (Low)', 'Helium Low'),
    ModelLevel('Medium', 'Gemini Helium (Medium)', 'Helium Medium'),
    ModelLevel('High', 'Gemini Helium (High)', 'Helium High'),
    ModelLevel('XHigh', 'Gemini Helium (XHigh)', 'Helium XHigh'),
  ]),
  ModelCategory('Gemini Carbon', [
    ModelLevel('Low', 'Gemini Carbon (Low)', 'Carbon Low'),
    ModelLevel('Medium', 'Gemini Carbon (Medium)', 'Carbon Medium'),
    ModelLevel('High', 'Gemini Carbon (High)', 'Carbon High'),
  ]),
  ModelCategory('Orchestrator', [
    ModelLevel('Neon', 'Orchestrator (Neon)', 'Orchestrator Neon'),
    ModelLevel('Carbon', 'Orchestrator (Carbon)', 'Orchestrator Carbon'),
  ]),
];

class ChatStep {
  final String kind; // thinking, tool, step
  final String name;
  final String detail;
  final String output;
  final String status; // active, done
  final double? duration;

  ChatStep({
    required this.kind,
    required this.name,
    required this.detail,
    this.output = '',
    this.status = 'done',
    this.duration,
  });

  factory ChatStep.fromJson(dynamic raw) {
    if (raw is String) {
      return ChatStep(kind: 'step', name: 'step', detail: raw, status: 'done');
    }
    final m = raw as Map<String, dynamic>;
    if (m['kind'] == 'thinking' || m['step_type'] == 'thinking' || m['step_type'] == 'thought') {
      return ChatStep(
        kind: 'thinking',
        name: 'Мысли',
        detail: (m['text'] ?? m['thought'] ?? '').toString(),
        status: 'done',
      );
    }
    final ti = (m['tool_info'] as Map<String, dynamic>?) ?? const {};
    final p = (ti['parameters'] as Map<String, dynamic>?) ?? const {};
    final name = (m['name'] ?? m['tool_name'] ?? ti['name'] ?? m['step_type'] ?? 'step').toString();
    final detail = (m['detail'] ?? p['Path'] ?? p['CommandLine'] ?? p['query'] ?? p['Prompt'] ?? m['text'] ?? '').toString();
    final output = (m['output'] ?? ti['output'] ?? '').toString();
    final done = m['state'] == 'DONE' || m['status'] == 'done';
    final dur = (m['duration_seconds'] is num) ? (m['duration_seconds'] as num).toDouble() : null;
    return ChatStep(
      kind: 'tool',
      name: name,
      detail: detail,
      output: output,
      status: done ? 'done' : 'active',
      duration: dur,
    );
  }
}

class ChatMessage {
  String role; // user, assistant
  String text;
  bool queued;
  bool inProgress;
  String? jobId;
  List<ChatStep> steps;

  ChatMessage({
    required this.role,
    required this.text,
    this.queued = false,
    this.inProgress = false,
    this.jobId,
    List<ChatStep>? steps,
  }) : steps = steps ?? [];
}

class NativeChatScreen extends StatefulWidget {
  const NativeChatScreen({super.key});

  @override
  State<NativeChatScreen> createState() => _NativeChatScreenState();
}

class _NativeChatScreenState extends State<NativeChatScreen> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _tvChannel = MethodChannel('com.antigravity.live/tv');

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _textInputCtrl = TextEditingController();

  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  late final AnimationController _glowAnim;

  String _conversationId = '';
  String _currentModel = 'Gemini Hydrogen (Medium)';
  String _modelShort = 'Hydrogen Medium';
  String _lang = 'ru-RU';
  bool _autoTts = false;

  bool _speechReady = false;
  bool _liveMode = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _overlayMode = false;
  bool _searchOpen = false;
  int _activeRequests = 0;
  DateTime? _lastBackAt;

  String _draftSpeech = '';
  Timer? _silenceTimer;
  Timer? _procTimer;

  List<ChatMessage> _messages = [];
  List<Map<String, dynamic>> _chats = [];
  List<Map<String, dynamic>> _apps = [];
  List<Map<String, dynamic>> _processes = [];
  List<Map<String, dynamic>> _usage = [];
  bool _procDockOpen = false;

  http.Client? _syncClient;
  StreamSubscription<String>? _syncSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _glowAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
    _initPrefsAndLoad();
    _initTts();
    _initTvChannel();
    _procTimer = Timer.periodic(const Duration(seconds: 3), (_) => _loadProcesses());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _glowAnim.dispose();
    _silenceTimer?.cancel();
    _procTimer?.cancel();
    _syncSub?.cancel();
    _syncClient?.close();
    _tts.stop();
    _speech.stop();
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    _textInputCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _stopListening();
      _tts.stop();
      setState(() => _isSpeaking = false);
      _syncSub?.cancel();
      _syncClient?.close();
    } else if (state == AppLifecycleState.resumed) {
      _connectSync();
      _loadChats();
      _loadApps();
      if (_conversationId.isNotEmpty) _loadHistory(_conversationId);
    }
  }

  Future<void> _resolveBaseUrl() async {
    final candidates = [kBaseUrl, kLanFallbackUrl];
    for (final base in candidates) {
      try {
        final r = await http.get(Uri.parse('$base/api/version')).timeout(const Duration(milliseconds: 2500));
        if (r.statusCode == 200) {
          kBaseUrl = base;
          return;
        }
      } catch (_) {}
    }
  }

  Future<void> _initPrefsAndLoad() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _conversationId = prefs.getString('agy_conv_id') ?? '';
      _currentModel = prefs.getString('agy_model') ?? 'Gemini Hydrogen (Medium)';
      _lang = prefs.getString('agy_lang') ?? 'ru-RU';
      _autoTts = prefs.getBool('agy_tts') ?? false;
      _modelShort = _findShortName(_currentModel);
    });
    await _resolveBaseUrl();
    _connectSync();
    _loadChats();
    _loadApps();
    _loadProcesses();
    if (_conversationId.isNotEmpty) {
      await _loadHistory(_conversationId);
    }
  }

  String _findShortName(String model) {
    for (final c in kModelCatalog) {
      for (final l in c.levels) {
        if (l.model == model) return l.shortName;
      }
    }
    return model;
  }

  Future<void> _initTts() async {
    await _tts.setSharedInstance(true);
    await _tts.setIosAudioCategory(
      IosTextToSpeechAudioCategory.playback,
      [
        IosTextToSpeechAudioCategoryOptions.allowBluetooth,
        IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
        IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
      ],
      IosTextToSpeechAudioMode.spokenAudio,
    );
    await _tts.setSpeechRate(0.52);
    _tts.setCompletionHandler(() {
      if (!mounted) return;
      setState(() => _isSpeaking = false);
      if (_liveMode && _activeRequests == 0) _startListening();
    });
    _tts.setCancelHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
    _tts.setErrorHandler((_) {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  void _initTvChannel() {
    _tvChannel.setMethodCallHandler((call) async {
      if (call.method == 'blue_toggle' || call.method == 'blue_down') {
        final fromBg = call.arguments == true;
        if (fromBg && mounted) {
          setState(() => _overlayMode = true);
        }
        if (!_liveMode) {
          await _tts.stop();
          setState(() {
            _isSpeaking = false;
            _liveMode = true;
          });
          await _startListening();
        } else {
          _silenceTimer?.cancel();
          await _stopListening();
          final text = _draftSpeech.trim();
          setState(() {
            _liveMode = false;
            _draftSpeech = '';
          });
          if (text.isNotEmpty) {
            _sendPrompt(text);
          }
        }
      } else if (call.method == 'back') {
        if (_scaffoldKey.currentState?.isDrawerOpen == true) {
          Navigator.of(context).pop();
        } else if (_overlayMode) {
          setState(() => _overlayMode = false);
          _tvChannel.invokeMethod('minimize');
        }
      }
    });
  }

  Future<void> _connectSync() async {
    _syncSub?.cancel();
    _syncClient?.close();
    final client = http.Client();
    _syncClient = client;
    try {
      final qs = _conversationId.isNotEmpty ? '?conversationId=${Uri.encodeComponent(_conversationId)}' : '';
      final req = http.Request('GET', Uri.parse('$kBaseUrl/api/sync$qs'));
      final resp = await client.send(req);
      _syncSub = resp.stream.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (!line.startsWith('data:')) return;
        try {
          final data = jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
          final type = data['type']?.toString() ?? '';
          final cid = data['conversationId']?.toString() ?? '';
          if (type == 'apps-updated') _loadApps();
          if (type == 'chats-updated' || type == 'job-done') _loadChats();
          if (type == 'proc-changed' || type == 'job-step') _loadProcesses();
          if (cid.isNotEmpty && cid == _conversationId && _activeRequests == 0) {
            _loadHistory(_conversationId, scrollToBottom: type == 'job-done');
          }
        } catch (_) {}
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _loadChats() async {
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/api/conversations')).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        final list = List<Map<String, dynamic>>.from(d['conversations'] ?? []);
        list.sort((a, b) => (b['updateTime'] ?? '').toString().compareTo((a['updateTime'] ?? '').toString()));
        if (mounted) setState(() => _chats = list);
      }
    } catch (_) {}
  }

  Future<void> _loadApps() async {
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/api/apps')).timeout(const Duration(seconds: 6));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        if (mounted) setState(() => _apps = List<Map<String, dynamic>>.from(d['apps'] ?? []));
      }
    } catch (_) {}
  }

  Future<void> _loadProcesses() async {
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/api/processes')).timeout(const Duration(seconds: 4));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        if (mounted) setState(() => _processes = List<Map<String, dynamic>>.from(d['processes'] ?? []));
      }
    } catch (_) {}
  }

  Future<void> _loadUsage({bool refresh = false}) async {
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/api/usage${refresh ? "?refresh=1" : ""}')).timeout(const Duration(seconds: 18));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        final items = List<Map<String, dynamic>>.from(d['usage'] ?? [])
            .where((u) => !RegExp(r'claude|gpt', caseSensitive: false).hasMatch((u['group'] ?? '').toString()))
            .toList();
        if (mounted) setState(() => _usage = items);
      }
    } catch (_) {}
  }

  Future<void> _loadHistory(String cid, {bool scrollToBottom = true}) async {
    if (cid.isEmpty) return;
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/api/conversations/$cid/messages?limit=40')).timeout(const Duration(seconds: 12));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        final rawMsgs = (d['messages'] as List?) ?? [];
        final parsed = rawMsgs.map((m) {
          final map = m as Map<String, dynamic>;
          final steps = ((map['steps'] as List?) ?? []).map((s) => ChatStep.fromJson(s)).toList();
          return ChatMessage(
            role: (map['role'] ?? 'assistant').toString(),
            text: (map['text'] ?? '').toString(),
            queued: map['queued'] == true,
            inProgress: map['inProgress'] == true,
            jobId: map['jobId']?.toString(),
            steps: steps,
          );
        }).toList();
        if (mounted && cid == _conversationId && _activeRequests == 0) {
          setState(() => _messages = parsed);
          if (scrollToBottom) _scrollDown();
        }
      }
    } catch (_) {}
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _startListening() async {
    if (!_speechReady) {
      await [Permission.microphone, Permission.speech].request();
      _speechReady = await _speech.initialize(
        onStatus: (s) {
          if (s == 'done' || s == 'notListening') {
            if (mounted) setState(() => _isListening = false);
            if (_liveMode && !_isSpeaking) {
              Future.delayed(const Duration(milliseconds: 300), () {
                if (_liveMode && !_isListening && !_isSpeaking && mounted) _startListening();
              });
            }
          }
        },
        onError: (_) {
          if (mounted) setState(() => _isListening = false);
        },
      );
    }
    if (!_speechReady || _isListening) return;
    setState(() => _isListening = true);
    await _speech.listen(
      localeId: _lang,
      listenOptions: stt.SpeechListenOptions(listenMode: stt.ListenMode.dictation, partialResults: true),
      onResult: (res) {
        final t = res.recognizedWords.trim();
        if (t.isEmpty || _isSpeaking) return;
        setState(() => _draftSpeech = t);
        _scrollDown();
        _silenceTimer?.cancel();
        _silenceTimer = Timer(const Duration(milliseconds: 2000), () async {
          final toSend = _draftSpeech.trim();
          if (toSend.isEmpty) return;
          setState(() => _draftSpeech = '');
          if (_liveMode) {
            try { await _speech.stop(); } catch (_) {}
            if (mounted) setState(() => _isListening = false);
            Future.delayed(const Duration(milliseconds: 220), () {
              if (_liveMode && !_isListening && !_isSpeaking && mounted) _startListening();
            });
          }
          _sendPrompt(toSend);
        });
      },
    );
  }

  Future<void> _stopListening() async {
    _silenceTimer?.cancel();
    if (_isListening || _speech.isListening) {
      await _speech.stop();
    }
    if (mounted) setState(() => _isListening = false);
  }

  Future<void> _speak(String text) async {
    final clean = text.replaceAll(RegExp(r'```[\s\S]*?```'), ' код ').replaceAll(RegExp(r'[*_`#>~]'), '').trim();
    if (clean.isEmpty) return;
    await _stopListening();
    setState(() => _isSpeaking = true);
    await _tts.setLanguage(_lang);
    await _tts.speak(clean);
  }

  Future<void> _sendPrompt(String prompt) async {
    final initialCid = _conversationId;
    var jobCid = initialCid;
    final userMsg = ChatMessage(role: 'user', text: prompt, queued: _activeRequests > 0);
    final botMsg = ChatMessage(role: 'assistant', text: '', inProgress: true);
    setState(() {
      _activeRequests++;
      _messages.add(userMsg);
      if (!userMsg.queued) _messages.add(botMsg);
    });
    _scrollDown();

    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse('$kBaseUrl/api/chat'));
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode({
        'prompt': prompt,
        'conversationId': initialCid,
        'model': _currentModel,
        'hidden': false,
      });
      final resp = await client.send(req);
      var currentEvent = 'message';
      await for (final line in resp.stream.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.startsWith('event:')) {
          currentEvent = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          final dataStr = line.substring(5).trim();
          if (dataStr.isEmpty) continue;
          try {
            final payload = jsonDecode(dataStr) as Map<String, dynamic>;
            if (currentEvent == 'job') {
              userMsg.jobId = payload['jobId']?.toString();
              if (payload['queued'] == true && mounted) {
                setState(() {
                  userMsg.queued = true;
                  _messages.remove(botMsg);
                });
              }
            } else if (currentEvent == 'started') {
              if (mounted) {
                setState(() {
                  userMsg.queued = false;
                  if (!_messages.contains(botMsg)) {
                    final idx = _messages.indexOf(userMsg);
                    if (idx >= 0) _messages.insert(idx + 1, botMsg);
                  }
                });
              }
            }
            if (payload['conversation_id'] != null) {
              jobCid = payload['conversation_id'].toString();
              if (initialCid.isEmpty && _conversationId.isEmpty) {
                _conversationId = jobCid;
                SharedPreferences.getInstance().then((p) => p.setString('agy_conv_id', _conversationId));
                _connectSync();
              }
            }
            if (currentEvent == 'step_update' && payload['step_update'] != null) {
              final su = payload['step_update'] as Map<String, dynamic>;
              if (su['step_type'] == 'agent_response' && su['text_delta'] != null) {
                if (mounted) setState(() => botMsg.text += su['text_delta'].toString());
              } else if (su['step_type'] != 'user_input' && su['step_type'] != 'system_message') {
                final step = ChatStep.fromJson(su);
                if (mounted) {
                  setState(() {
                    final idx = botMsg.steps.indexWhere((s) => s.name == step.name && s.detail == step.detail);
                    if (idx >= 0) botMsg.steps[idx] = step;
                    else botMsg.steps.add(step);
                  });
                }
              }
              _scrollDown();
            } else if (currentEvent == 'result' && payload['result'] != null) {
              final res = payload['result'] as Map<String, dynamic>;
              if (res['conversation_id'] != null) {
                jobCid = res['conversation_id'].toString();
                if (initialCid.isEmpty && _conversationId.isEmpty) {
                  _conversationId = jobCid;
                  SharedPreferences.getInstance().then((p) => p.setString('agy_conv_id', _conversationId));
                }
              }
              if (res['response'] != null && mounted) {
                setState(() => botMsg.text = res['response'].toString());
              }
            }
          } catch (_) {}
        }
      }
      if (mounted) {
        setState(() => botMsg.inProgress = false);
        if (_autoTts && botMsg.text.trim().isNotEmpty && _conversationId == jobCid) {
          _speak(botMsg.text);
        }
      }
      _loadChats();
    } catch (e) {
      if (mounted) {
        setState(() {
          botMsg.inProgress = false;
          if (botMsg.text.isEmpty) botMsg.text = 'Ошибка соединения: $e';
        });
      }
    } finally {
      client.close();
      if (mounted) setState(() => _activeRequests = (_activeRequests - 1).clamp(0, 999));
    }
  }

  Future<void> _stopCurrentOrTts() async {
    if (_activeRequests > 0) {
      try {
        await http.post(
          Uri.parse('$kBaseUrl/api/chat/stop'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'conversationId': _conversationId}),
        );
      } catch (_) {}
    }
    await _tts.stop();
    if (mounted) setState(() => _isSpeaking = false);
    if (_liveMode && !_isListening) _startListening();
  }

  void _openModelSheet() {
    _loadUsage();
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A0B0F),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.68,
          maxChildSize: 0.88,
          builder: (_, sc) => ListView(
            controller: sc,
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Выбор модели', style: TextStyle(fontSize: 15, color: Color(0xFF8E94A0))),
              const SizedBox(height: 10),
              for (final cat in kModelCatalog)
                ExpansionTile(
                  initiallyExpanded: cat.levels.any((l) => l.model == _currentModel),
                  title: Text(cat.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10, left: 12, right: 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: cat.levels.map((lvl) {
                          final active = lvl.model == _currentModel;
                          return ChoiceChip(
                            label: Text(lvl.label),
                            selected: active,
                            selectedColor: const Color(0x384F9CFF),
                            onSelected: (_) async {
                              setState(() {
                                _currentModel = lvl.model;
                                _modelShort = lvl.shortName;
                              });
                              setSheetState(() {});
                              final prefs = await SharedPreferences.getInstance();
                              prefs.setString('agy_model', _currentModel);
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              const Divider(color: Color(0x1FFFFFFF)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Usage (лимиты)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  TextButton(
                    onPressed: () async {
                      await _loadUsage(refresh: true);
                      setSheetState(() {});
                    },
                    child: const Text('Обновить'),
                  ),
                ],
              ),
              if (_usage.isEmpty)
                const Text('Загрузка…', style: TextStyle(color: Color(0xFF8E94A0), fontSize: 12.5))
              else
                ..._usage.map((u) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(u['kind'] == 'weekly' ? 'Weekly limit' : '5h limit',
                              style: const TextStyle(color: Color(0xFF8E94A0))),
                          Text('${u['remaining']} left', style: const TextStyle(color: Color(0xFF6EE7A8))),
                        ],
                      ),
                    )),
            ],
          ),
        ),
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A0B0F),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Настройки', style: TextStyle(fontSize: 15, color: Color(0xFF8E94A0))),
              ),
              const SizedBox(height: 12),
              ListTile(
                title: const Text('Язык речи'),
                trailing: DropdownButton<String>(
                  value: _lang,
                  dropdownColor: const Color(0xFF14161D),
                  items: const [
                    DropdownMenuItem(value: 'ru-RU', child: Text('Русский (RU)')),
                    DropdownMenuItem(value: 'uk-UA', child: Text('Українська (UK)')),
                    DropdownMenuItem(value: 'en-US', child: Text('English (EN)')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => _lang = v);
                    setSheetState(() {});
                    final prefs = await SharedPreferences.getInstance();
                    prefs.setString('agy_lang', v);
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('Озвучка ответов'),
                value: _autoTts,
                onChanged: (v) async {
                  setState(() => _autoTts = v);
                  setSheetState(() {});
                  if (!v) _tts.stop();
                  final prefs = await SharedPreferences.getInstance();
                  prefs.setBool('agy_tts', v);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openTextInputDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0E1016),
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _textInputCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Введите сообщение…',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(18))),
                ),
                onSubmitted: (val) {
                  final t = val.trim();
                  if (t.isNotEmpty) {
                    _textInputCtrl.clear();
                    Navigator.pop(ctx);
                    _sendPrompt(t);
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.send, color: Color(0xFF7BE0FF)),
              onPressed: () {
                final t = _textInputCtrl.text.trim();
                if (t.isNotEmpty) {
                  _textInputCtrl.clear();
                  Navigator.pop(ctx);
                  _sendPrompt(t);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final statusLabel = _isSpeaking
        ? 'Озвучиваю…'
        : _activeRequests > 0
            ? 'Выполняю…'
            : _isListening
                ? 'Слушаю…'
                : 'Говорите';

    if (_overlayMode) {
      // Compact floating overlay at bottom showing last 2 messages + glowing pill
      final tail = <ChatMessage>[];
      if (_messages.isNotEmpty) {
        final start = _messages.length >= 2 ? _messages.length - 2 : 0;
        tail.addAll(_messages.sublist(start));
      }
      return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isDrawerOpen == true) {
          Navigator.of(context).pop();
          return;
        }
        if (_overlayMode) {
          setState(() => _overlayMode = false);
          _tvChannel.invokeMethod('minimize');
          return;
        }
        if (_procDockOpen) {
          setState(() => _procDockOpen = false);
          return;
        }
        final now = DateTime.now();
        if (_lastBackAt == null || now.difference(_lastBackAt!).inSeconds >= 2) {
          _lastBackAt = now;
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Нажмите «Назад» ещё раз для выхода'),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        _tvChannel.invokeMethod('exit');
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () {
                  setState(() => _overlayMode = false);
                  _tvChannel.invokeMethod('minimize');
                },
                child: Container(color: const Color(0x66000000)),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tail.isNotEmpty || _draftSpeech.isNotEmpty)
                    Container(
                      constraints: const BoxConstraints(maxWidth: 640, maxHeight: 320),
                      margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      decoration: BoxDecoration(
                        color: const Color(0xEB0A0B0F),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0x287BE0FF)),
                      ),
                      child: SingleChildScrollView(
                        reverse: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final m in tail)
                              m.role == 'user' ? _buildUserBubble(m) : _buildAssistantBubble(m),
                            if (_draftSpeech.isNotEmpty)
                              _buildUserBubble(ChatMessage(role: 'user', text: _draftSpeech), isDraft: true),
                          ],
                        ),
                      ),
                    ),
                  _buildBottomDock(statusLabel),
                ],
              ),
            ),
          ],
        ),
      ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isDrawerOpen == true) {
          Navigator.of(context).pop();
          return;
        }
        if (_overlayMode) {
          setState(() => _overlayMode = false);
          _tvChannel.invokeMethod('minimize');
          return;
        }
        if (_procDockOpen) {
          setState(() => _procDockOpen = false);
          return;
        }
        final now = DateTime.now();
        if (_lastBackAt == null || now.difference(_lastBackAt!).inSeconds >= 2) {
          _lastBackAt = now;
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Нажмите «Назад» ещё раз для выхода'),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        _tvChannel.invokeMethod('exit');
      },
      child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.black,
      drawer: _buildDrawer(),
      body: Stack(
        children: [
          Column(
            children: [
              _buildHeader(),
              Expanded(
                child: RefreshIndicator(
                  color: const Color(0xFF7BE0FF),
                  backgroundColor: const Color(0xFF12141A),
                  onRefresh: () async {
                    if (_conversationId.isNotEmpty) await _loadHistory(_conversationId);
                    await _loadChats();
                  },
                  child: _messages.isEmpty && _draftSpeech.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 220),
                            Center(
                              child: Text(
                                'Нажмите на микрофон внизу и говорите.',
                                style: TextStyle(color: Color(0xFF8E94A0), fontSize: 15),
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 140),
                          itemCount: _messages.length + (_draftSpeech.isNotEmpty ? 1 : 0),
                          itemBuilder: (_, idx) {
                            if (idx == _messages.length) {
                              return _buildUserBubble(ChatMessage(role: 'user', text: _draftSpeech), isDraft: true);
                            }
                            final m = _messages[idx];
                            return m.role == 'user' ? _buildUserBubble(m) : _buildAssistantBubble(m);
                          },
                        ),
                ),
              ),
            ],
          ),
          // Bottom glowing pill + active processes dock
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomDock(statusLabel),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildHeader() {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _circleBtn(Icons.menu, () {
              _loadApps();
              _loadChats();
              _scaffoldKey.currentState?.openDrawer();
            }),
            GestureDetector(
              onTap: _openModelSheet,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: const Color(0xC71C1D22),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x1AFFFFFF)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isListening
                            ? const Color(0xFF4CD98C)
                            : (_activeRequests > 0 || _isSpeaking)
                                ? const Color(0xFF4F9CFF)
                                : const Color(0xFF7BE0FF),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(_modelShort, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                    const SizedBox(width: 4),
                    const Icon(Icons.keyboard_arrow_down, size: 16, color: Color(0xFF8E94A0)),
                  ],
                ),
              ),
            ),
            _circleBtn(Icons.more_horiz, _openSettingsSheet),
          ],
        ),
      ),
    );
  }

  Widget _circleBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: const Color(0xC71C1D22),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        child: Icon(icon, size: 20, color: Colors.white),
      ),
    );
  }

  Future<void> _showDrawerItemMenu({
    required String title,
    required Future<void> Function(String newTitle) onRename,
    required Future<void> Function() onDelete,
  }) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF15171E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF8E94A0), fontSize: 13)),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Colors.white),
                title: const Text('Переименовать'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Color(0xFFFF7B7B)),
                title: const Text('Удалить', style: TextStyle(color: Color(0xFFFF7B7B))),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == 'delete') {
      await onDelete();
    } else if (action == 'rename' && mounted) {
      final ctrl = TextEditingController(text: title);
      final next = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF15171E),
          title: const Text('Переименовать'),
          content: TextField(controller: ctrl, autofocus: true),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Сохранить')),
          ],
        ),
      );
      if (next != null && next.isNotEmpty) {
        await onRename(next);
      }
    }
  }

  Widget _buildDrawer() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredChats = q.isEmpty
        ? _chats
        : _chats.where((c) => (c['title'] ?? '').toString().toLowerCase().contains(q)).toList();

    return Drawer(
      backgroundColor: Colors.black,
      width: 330,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Antigravity', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
                  Container(
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFF14151A),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0x1AFFFFFF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(_searchOpen ? Icons.search_off : Icons.search, size: 19),
                          onPressed: () => setState(() {
                            _searchOpen = !_searchOpen;
                            if (!_searchOpen) _searchCtrl.clear();
                          }),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 19),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_searchOpen) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _searchCtrl,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Поиск по чатам…',
                    filled: true,
                    fillColor: const Color(0xFF14151A),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text('Приложения', style: TextStyle(fontSize: 12.5, color: Color(0xFF8E94A0))),
              const SizedBox(height: 4),
              ..._apps.map((app) => ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.apps, color: Color(0xFF7BE0FF), size: 18),
                    title: Text((app['title'] ?? app['slug']).toString(), overflow: TextOverflow.ellipsis),
                    onLongPress: () => _showDrawerItemMenu(
                      title: (app['title'] ?? app['slug']).toString(),
                      onRename: (next) async {
                        await http.post(
                          Uri.parse('$kBaseUrl/api/apps/rename'),
                          headers: {'Content-Type': 'application/json'},
                          body: jsonEncode({'slug': app['slug'], 'title': next}),
                        );
                        _loadApps();
                      },
                      onDelete: () async {
                        await http.post(
                          Uri.parse('$kBaseUrl/api/apps/delete'),
                          headers: {'Content-Type': 'application/json'},
                          body: jsonEncode({'slug': app['slug']}),
                        );
                        _loadApps();
                      },
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => MiniAppWebViewScreen(
                          title: (app['title'] ?? app['slug']).toString(),
                          url: '$kBaseUrl${app['url']}',
                        ),
                      ));
                    },
                  )),
              const SizedBox(height: 8),
              const Text('Чаты', style: TextStyle(fontSize: 12.5, color: Color(0xFF8E94A0))),
              const SizedBox(height: 4),
              Expanded(
                child: ListView.builder(
                  itemCount: filteredChats.length,
                  itemBuilder: (_, i) {
                    final c = filteredChats[i];
                    final active = c['id'] == _conversationId;
                    return ListTile(
                      dense: true,
                      selected: active,
                      selectedTileColor: const Color(0xFF1A1B20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      title: Text((c['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onLongPress: () => _showDrawerItemMenu(
                        title: (c['title'] ?? '').toString(),
                        onRename: (next) async {
                          await http.post(
                            Uri.parse('$kBaseUrl/api/conversations/${c['id']}/rename'),
                            headers: {'Content-Type': 'application/json'},
                            body: jsonEncode({'title': next}),
                          );
                          _loadChats();
                        },
                        onDelete: () async {
                          await http.post(Uri.parse('$kBaseUrl/api/conversations/${c['id']}/delete'));
                          _loadChats();
                          if (c['id'] == _conversationId) {
                            setState(() {
                              _conversationId = '';
                              _messages = [];
                            });
                          }
                        },
                      ),
                      onTap: () async {
                        Navigator.pop(context);
                        setState(() {
                          _conversationId = c['id'].toString();
                          _messages = [];
                        });
                        final prefs = await SharedPreferences.getInstance();
                        prefs.setString('agy_conv_id', _conversationId);
                        _connectSync();
                        _loadHistory(_conversationId);
                      },
                    );
                  },
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E6EF4),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.edit, size: 16),
                  label: const Text('Чат'),
                  onPressed: () async {
                    Navigator.pop(context);
                    setState(() {
                      _conversationId = '';
                      _messages = [];
                    });
                    final prefs = await SharedPreferences.getInstance();
                    prefs.remove('agy_conv_id');
                    _connectSync();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUserBubble(ChatMessage m, {bool isDraft = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (m.queued && m.jobId != null)
            IconButton(
              icon: const Icon(Icons.close, size: 16, color: Color(0xFFFF8A8A)),
              onPressed: () async {
                await http.post(
                  Uri.parse('$kBaseUrl/api/chat/stop'),
                  headers: {'Content-Type': 'application/json'},
                  body: jsonEncode({'jobId': m.jobId}),
                );
                setState(() => _messages.remove(m));
              },
            ),
          Flexible(
            child: Opacity(
              opacity: isDraft ? 0.75 : 1.0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  color: const Color(0xFF16171A),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(m.text, style: const TextStyle(fontSize: 15.5, height: 1.4)),
              ),
            ),
          ),
          if (m.queued)
            const Padding(
              padding: EdgeInsets.only(left: 6, bottom: 4),
              child: Icon(Icons.schedule, size: 15, color: Color(0xFF8E94A0)),
            ),
        ],
      ),
    );
  }

  Widget _buildAssistantBubble(ChatMessage m) {
    final latestTitle = m.inProgress
        ? (m.steps.isNotEmpty ? '${m.steps.last.name}: ${m.steps.last.detail}' : 'Выполняю…')
        : 'Процессы';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.steps.isNotEmpty || m.inProgress)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: const Color(0x0AFFFFFF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x14FFFFFF)),
              ),
              child: ExpansionTile(
                dense: true,
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: m.inProgress ? const Color(0xFF4F9CFF) : const Color(0xFF6EE7A8),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        '$latestTitle  ${m.steps.length}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: m.inProgress ? const Color(0xFF8E94A0) : const Color(0xFF6EE7A8),
                        ),
                      ),
                    ),
                  ],
                ),
                children: m.steps
                    .map((s) => ExpansionTile(
                          dense: true,
                          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                          title: Text(
                            '${s.name}: ${s.detail}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1)),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  s.output.isNotEmpty ? '${s.detail}\n\n${s.output}' : s.detail,
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF9AA5B8)),
                                ),
                              ),
                            ),
                          ],
                        ))
                    .toList(),
              ),
            ),
          if (m.text.isNotEmpty)
            SelectableText(m.text, style: const TextStyle(fontSize: 15.5, height: 1.5, color: Color(0xFFF3F5F8))),
        ],
      ),
    );
  }

  Widget _buildBottomDock(String statusLabel) {
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).padding.bottom + 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xD8000000), Colors.black],
          stops: [0.0, 0.35, 0.6],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_processes.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: const Color(0xEB12141A),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0x387BE0FF)),
              ),
              child: Column(
                children: [
                  InkWell(
                    onTap: () => setState(() => _procDockOpen = !_procDockOpen),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF7BE0FF)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${_processes.last['name']}: ${_processes.last['detail']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          CircleAvatar(
                            radius: 10,
                            backgroundColor: const Color(0x384F9CFF),
                            child: Text('${_processes.length}', style: const TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_procDockOpen)
                    ..._processes.map((p) => ListTile(
                          dense: true,
                          title: Text('${p['name']} (${p['elapsed']}s)', style: const TextStyle(fontSize: 12)),
                          subtitle: Text((p['detail'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.close, size: 16, color: Color(0xFFFF8080)),
                            onPressed: () async {
                              await http.post(
                                Uri.parse('$kBaseUrl/api/processes/stop'),
                                headers: {'Content-Type': 'application/json'},
                                body: jsonEncode({'id': p['id'], 'pid': p['pid'] ?? 0}),
                              );
                              _loadProcesses();
                            },
                          ),
                        )),
                ],
              ),
            ),
          RepaintBoundary(
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _glowAnim,
                    builder: (_, __) => CustomPaint(
                      size: const Size(double.infinity, 130),
                      painter: _AuraPainter(
                        pulse: _glowAnim.value,
                        active: _isListening || _isSpeaking || _activeRequests > 0,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AnimatedBuilder(
                    animation: _glowAnim,
                    builder: (_, child) {
                      final glowAlpha = _isListening || _isSpeaking ? 0.42 + 0.25 * _glowAnim.value : 0.18;
                      return Container(
                        height: 56,
                        constraints: const BoxConstraints(maxWidth: 440),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xEB0E1119),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Color.fromRGBO(123, 224, 255, glowAlpha + 0.15)),
                          boxShadow: [
                            BoxShadow(
                              color: Color.fromRGBO(79, 156, 255, glowAlpha * 0.65),
                              blurRadius: _isListening || _isSpeaking ? 26 : 14,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                        child: child,
                      );
                    },
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.add, size: 22),
                          onPressed: _openTextPromptDialog,
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: _toggleLiveMic,
                            child: Center(
                              child: Text(
                                statusLabel,
                                style: const TextStyle(fontSize: 14.5, color: Color(0xD2DCEEFF)),
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _liveMode ? const Color(0x4D4F9CFF) : const Color(0x1FFFFFFF),
                          ),
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              _isListening ? Icons.mic : Icons.mic_none,
                              size: 20,
                              color: _liveMode ? const Color(0xFF7BE0FF) : Colors.white,
                            ),
                            onPressed: _toggleLiveMic,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _stopCurrentOrTts,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
  Future<void> _toggleLiveMic() async {
    if (!_liveMode) {
      setState(() => _liveMode = true);
      await _startListening();
    } else {
      await _stopListening();
      final toSend = _draftSpeech.trim();
      setState(() {
        _liveMode = false;
        _draftSpeech = '';
      });
      if (toSend.isNotEmpty) _sendPrompt(toSend);
    }
  }

  Future<void> _openTextPromptDialog() async {
    _textInputCtrl.clear();
    final txt = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF15171E),
        title: const Text('Сообщение или ссылка'),
        content: TextField(
          controller: _textInputCtrl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'Введите текст или вставьте ссылку…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(ctx, _textInputCtrl.text.trim()), child: const Text('Отправить')),
        ],
      ),
    );
    if (txt != null && txt.isNotEmpty) {
      _sendPrompt(txt);
    }
  }
}

class _AuraPainter extends CustomPainter {
  final double pulse;
  final bool active;
  _AuraPainter({required this.pulse, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final intensity = active ? (0.78 + 0.22 * pulse) : (0.48 + 0.14 * pulse);

    final pCenter = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, 0.7),
        radius: 0.75,
        colors: [
          Color.fromRGBO(79, 156, 255, 0.45 * intensity),
          Color.fromRGBO(123, 224, 255, 0.20 * intensity),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(w * 0.1, 0, w * 0.8, h));

    final pLeft = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.5, 0.75),
        radius: 0.65,
        colors: [
          Color.fromRGBO(110, 100, 255, 0.30 * intensity),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(0, 0, w * 0.7, h));

    final pRight = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.5, 0.75),
        radius: 0.65,
        colors: [
          Color.fromRGBO(102, 227, 255, 0.30 * intensity),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(w * 0.3, 0, w * 0.7, h));

    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), pLeft);
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), pRight);
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), pCenter);
  }

  @override
  bool shouldRepaint(covariant _AuraPainter old) => old.pulse != pulse || old.active != active;
}

class MiniAppWebViewScreen extends StatefulWidget {
  final String title;
  final String url;
  const MiniAppWebViewScreen({super.key, required this.title, required this.url});

  @override
  State<MiniAppWebViewScreen> createState() => _MiniAppWebViewScreenState();
}

class _MiniAppWebViewScreenState extends State<MiniAppWebViewScreen> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF050608),
        title: Text(widget.title, style: const TextStyle(fontSize: 16)),
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
