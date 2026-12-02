import 'dart:io';
import 'package:flutter/material.dart';
import 'osc_client.dart';
import 'eq_editors.dart';

void main() {
  runApp(const X32StageMixApp());
}

class X32StageMixApp extends StatelessWidget {
  const X32StageMixApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'X32 StageMix Custom',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121417),
      ),
      home: const StageMixMainScreen(),
    );
  }
}

enum FaderLayer {
  ch1_8('CH 1-8'),
  ch9_16('CH 9-16'),
  ch17_24('CH 17-24'),
  ch25_32('CH 25-32'),
  aux1_8('AUX 1-8'),
  fxRet1_8('FX RET'),
  bus1_8('BUS 1-8'),
  bus9_16('BUS 9-16'),
  mtx1_6('MTX 1-6'),
  dca1_8('DCA 1-8');

  final String label;
  const FaderLayer(this.label);
}

class StageMixMainScreen extends StatefulWidget {
  const StageMixMainScreen({super.key});

  @override
  State<StageMixMainScreen> createState() => _StageMixMainScreenState();
}

class _StageMixMainScreenState extends State<StageMixMainScreen> {
  final X32OscClient _osc = X32OscClient();
  final TextEditingController _ipController = TextEditingController(text: '192.168.1.50');

  bool _connected = false;
  String _consoleName = 'OFFLINE';
  FaderLayer _currentLayer = FaderLayer.ch1_8;

  // Sends on Fader 状態 (null = Main LR, 1~16 = Mix Bus 1~16)
  int? _sofBus;

  // 選択中チャンネル
  String _selectedChannelPrefix = '/ch/01';

  // パラメータキャッシュ
  final Map<String, double> _floats = {};
  final Map<String, int> _ints = {};
  final Map<String, String> _strings = {};

  static const List<Color> _x32Colors = [
    Color(0xFF3A3F47),
    Color(0xFFD32F2F),
    Color(0xFF388E3C),
    Color(0xFFFBC02D),
    Color(0xFF1976D2),
    Color(0xFFC2185B),
    Color(0xFF0097A7),
    Color(0xFFE0E0E0),
    Color(0xFF546E7A),
    Color(0xFFE57373),
    Color(0xFF81C784),
    Color(0xFFFFF176),
    Color(0xFF64B5F6),
    Color(0xFFF06292),
    Color(0xFF4DD0E1),
    Color(0xFFFFFFFF),
  ];

  @override
  void initState() {
    super.initState();
    _floats['/main/st/mix/fader'] = 0.75;
    _ints['/main/st/mix/on'] = 1;
    _loadSavedIpAndAutoScan();
  }

  File get _ipCacheFile => File('${Directory.systemTemp.path}/x32_last_ip.txt');

  Future<void> _loadSavedIpAndAutoScan() async {
    try {
      if (await _ipCacheFile.exists()) {
        final saved = (await _ipCacheFile.readAsString()).trim();
        if (saved.isNotEmpty) {
          _ipController.text = saved;
        }
      }
    } catch (_) {}

    final consoles = await X32OscClient.discoverConsoles(timeout: const Duration(milliseconds: 1200));
    if (consoles.isNotEmpty && mounted && !_connected) {
      _ipController.text = consoles.first.ip;
      _connect();
    }
  }

  Future<void> _saveIp(String ip) async {
    try {
      await _ipCacheFile.writeAsString(ip.trim());
    } catch (_) {}
  }

  Future<void> _connect() async {
    final targetIp = _ipController.text.trim();
    await _saveIp(targetIp);

    await _osc.connect(
      ipAddress: targetIp,
      onMessage: (address, args) {
        if (!mounted) return;
        setState(() {
          if (address == '/xinfo' && args.length >= 2) {
            _consoleName = '${args[1]} (${args[0]})';
          } else if (args.isNotEmpty) {
            final val = args[0];
            if (val is double) {
              _floats[address] = val.clamp(0.0, 1.0);
            } else if (val is int) {
              _ints[address] = val;
            } else if (val is String) {
              _strings[address] = val.trim();
            }
          }
        });
      },
    );
    setState(() {
      _connected = true;
      _consoleName = 'CONNECTING...';
    });
    _syncCurrentView();
  }

  void _disconnect() {
    _osc.disconnect();
    setState(() {
      _connected = false;
      _consoleName = 'OFFLINE';
    });
  }

  void _syncCurrentView() {
    if (!_connected) return;
    final prefixes = _getLayerPrefixes(_currentLayer);
    final queries = <String>[
      '/main/st/mix/fader',
      '/main/st/mix/on',
    ];

    for (final p in prefixes) {
      queries.add('$p/config/name');
      queries.add('$p/config/color');
      queries.add('$p/mix/on');
      queries.add('$p/mix/pan');
      if (p.startsWith('/ch/')) {
        queries.add('$p/preamp/hpon');
        queries.add('$p/preamp/hpf');
      }
      if (_sofBus != null && (p.startsWith('/ch/') || p.startsWith('/auxin/') || p.startsWith('/fxrtn/'))) {
        final busStr = _sofBus!.toString().padLeft(2, '0');
        queries.add('$p/mix/$busStr/level');
      } else {
        queries.add('$p/mix/fader');
      }
    }

    if (_sofBus != null) {
      final busStr = _sofBus!.toString().padLeft(2, '0');
      queries.add('/bus/$busStr/mix/fader');
      queries.add('/bus/$busStr/mix/on');
      queries.add('/bus/$busStr/config/name');
    }

    _osc.syncAddresses(queries);
  }

  List<String> _getLayerPrefixes(FaderLayer layer) {
    switch (layer) {
      case FaderLayer.ch1_8:
        return List.generate(8, (i) => '/ch/${(i + 1).toString().padLeft(2, '0')}');
      case FaderLayer.ch9_16:
        return List.generate(8, (i) => '/ch/${(i + 9).toString().padLeft(2, '0')}');
      case FaderLayer.ch17_24:
        return List.generate(8, (i) => '/ch/${(i + 17).toString().padLeft(2, '0')}');
      case FaderLayer.ch25_32:
        return List.generate(8, (i) => '/ch/${(i + 25).toString().padLeft(2, '0')}');
      case FaderLayer.aux1_8:
        return List.generate(8, (i) => '/auxin/${(i + 1).toString().padLeft(2, '0')}');
      case FaderLayer.fxRet1_8:
        return List.generate(8, (i) => '/fxrtn/${(i + 1).toString().padLeft(2, '0')}');
      case FaderLayer.bus1_8:
        return List.generate(8, (i) => '/bus/${(i + 1).toString().padLeft(2, '0')}');
      case FaderLayer.bus9_16:
        return List.generate(8, (i) => '/bus/${(i + 9).toString().padLeft(2, '0')}');
      case FaderLayer.mtx1_6:
        return [
          ...List.generate(6, (i) => '/mtx/${(i + 1).toString().padLeft(2, '0')}'),
          '/main/m',
          '/main/st',
        ];
      case FaderLayer.dca1_8:
        return List.generate(8, (i) => '/dca/${i + 1}');
    }
  }

  String _defaultChannelLabel(String prefix) {
    if (prefix.startsWith('/ch/')) return 'CH ${prefix.split('/').last}';
    if (prefix.startsWith('/auxin/')) return 'AUX ${prefix.split('/').last}';
    if (prefix.startsWith('/fxrtn/')) return 'FXR ${prefix.split('/').last}';
    if (prefix.startsWith('/bus/')) return 'BUS ${prefix.split('/').last}';
    if (prefix.startsWith('/mtx/')) return 'MTX ${prefix.split('/').last}';
    if (prefix == '/main/m') return 'MONO/C';
    if (prefix == '/main/st') return 'MAIN LR';
    if (prefix.startsWith('/dca/')) return 'DCA ${prefix.split('/').last}';
    return prefix;
  }

  String _faderToDb(double v) {
    if (v <= 0.001) return '-∞';
    if (v >= 0.75) {
      final db = (v - 0.75) / 0.25 * 10.0;
      return '+${db.toStringAsFixed(1)}';
    } else if (v >= 0.5) {
      final db = (v - 0.75) / 0.25 * 10.0;
      return db.toStringAsFixed(1);
    } else if (v >= 0.25) {
      final db = -10.0 + (v - 0.5) / 0.25 * 20.0;
      return db.toStringAsFixed(1);
    } else {
      final db = -30.0 + (v - 0.25) / 0.25 * 60.0;
      return db.toStringAsFixed(1);
    }
  }

  void _showConnectionDialog() {
    List<DiscoveredConsole> discovered = [];
    bool scanning = true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (scanning) {
            scanning = false;
            X32OscClient.discoverConsoles().then((list) {
              if (ctx.mounted) {
                setDialogState(() => discovered = list);
              }
            });
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1E2228),
            title: Row(
              children: [
                const Text('X32 Compact 接続設定'),
                const Spacer(),
                IconButton(
                  tooltip: '再スキャン',
                  onPressed: () => setDialogState(() => scanning = true),
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('自動検出されたコンソール:', style: TextStyle(fontSize: 12, color: Colors.white70)),
                  const SizedBox(height: 6),
                  if (discovered.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Wi-Fi内のX32を検索中 / 未検出（直接IP入力可）',
                          style: TextStyle(fontSize: 12, color: Colors.white38)),
                    )
                  else
                    ...discovered.map(
                      (c) => ListTile(
                        dense: true,
                        tileColor: Colors.teal.withValues(alpha: 0.15),
                        leading: const Icon(Icons.settings_input_component, color: Colors.tealAccent),
                        title: Text('${c.name} (${c.model})'),
                        subtitle: Text('IP: ${c.ip} / FW: ${c.firmware}'),
                        onTap: () {
                          _ipController.text = c.ip;
                          _connect();
                          Navigator.pop(ctx);
                        },
                      ),
                    ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _ipController,
                    decoration: const InputDecoration(
                      labelText: 'X32 IPアドレス (手動入力)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (_connected)
                TextButton(
                  onPressed: () {
                    _disconnect();
                    Navigator.pop(ctx);
                  },
                  child: const Text('切断', style: TextStyle(color: Colors.redAccent)),
                ),
              ElevatedButton(
                onPressed: () {
                  _connect();
                  Navigator.pop(ctx);
                },
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal),
                child: const Text('接続'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSceneDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E2228),
        title: const Text('SCENE RECALL (X32本体シーン呼出)'),
        content: SizedBox(
          width: 420,
          height: 260,
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              childAspectRatio: 1.8,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
            ),
            itemCount: 30,
            itemBuilder: (_, idx) {
              final sceneLabel = idx.toString().padLeft(2, '0');
              return OutlinedButton(
                onPressed: () {
                  _osc.sendCommand('/-action/goscene', intVal: idx);
                  Navigator.pop(ctx);
                  Future.delayed(const Duration(milliseconds: 300), _syncCurrentView);
                },
                child: Text('SC $sceneLabel', style: const TextStyle(fontSize: 12)),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  void _openChannelProcessorModal() {
    final name = _strings['$_selectedChannelPrefix/config/name'] ??
        _defaultChannelLabel(_selectedChannelPrefix);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      backgroundColor: Colors.transparent,
      builder: (_) => ChannelProcessorSheet(
        osc: _osc,
        channelPrefix: _selectedChannelPrefix,
        channelName: name.isEmpty ? _defaultChannelLabel(_selectedChannelPrefix) : name,
        floats: _floats,
        ints: _ints,
        strings: _strings,
        onSyncRequested: _syncCurrentView,
      ),
    );
  }

  void _openGeqModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      backgroundColor: Colors.transparent,
      builder: (_) => GeqEditorSheet(
        osc: _osc,
        floats: _floats,
      ),
    );
  }

  @override
  void dispose() {
    _osc.disconnect();
    _ipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefixes = _getLayerPrefixes(_currentLayer);
    final isSofActive = _sofBus != null;

    final String masterFaderAddr = isSofActive
        ? '/bus/${_sofBus!.toString().padLeft(2, '0')}/mix/fader'
        : '/main/st/mix/fader';
    final String masterOnAddr = isSofActive
        ? '/bus/${_sofBus!.toString().padLeft(2, '0')}/mix/on'
        : '/main/st/mix/on';
    final String masterLabel = isSofActive
        ? (_strings['/bus/${_sofBus!.toString().padLeft(2, '0')}/config/name']?.isNotEmpty == true
            ? _strings['/bus/${_sofBus!.toString().padLeft(2, '0')}/config/name']!
            : 'BUS ${_sofBus!.toString().padLeft(2, '0')}')
        : 'MAIN LR';

    final selectedLabel = _strings['$_selectedChannelPrefix/config/name']?.isNotEmpty == true
        ? _strings['$_selectedChannelPrefix/config/name']!
        : _defaultChannelLabel(_selectedChannelPrefix);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // ① トップナビゲーションバー
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: const BoxDecoration(
                color: Color(0xFF1A1D22),
                border: Border(bottom: BorderSide(color: Colors.white12)),
              ),
              child: Row(
                children: [
                  // 接続ステータス
                  InkWell(
                    onTap: _showConnectionDialog,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: _connected
                            ? Colors.teal.withValues(alpha: 0.25)
                            : Colors.red.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: _connected ? Colors.tealAccent : Colors.redAccent,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _connected ? Icons.wifi : Icons.wifi_off,
                            size: 15,
                            color: _connected ? Colors.tealAccent : Colors.redAccent,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _consoleName,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),

                  // チャンネルプロセッサ（HA / LowCut / PAN / Gate / Comp / 4-PEQ / Sends）起動ボタン
                  ElevatedButton.icon(
                    onPressed:
                        _selectedChannelPrefix.startsWith('/dca/') ? null : _openChannelProcessorModal,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.cyan.shade900,
                      foregroundColor: Colors.cyanAccent,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 36),
                    ),
                    icon: const Icon(Icons.tune, size: 16),
                    label: Text('$selectedLabel EDIT', style: const TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(width: 6),

                  // 31バンドGEQ起動ボタン
                  ElevatedButton.icon(
                    onPressed: _openGeqModal,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade900,
                      foregroundColor: Colors.greenAccent,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 36),
                    ),
                    icon: const Icon(Icons.equalizer, size: 16),
                    label: const Text('31-GEQ', style: TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(width: 6),

                  // SCENE呼出ボタン
                  OutlinedButton(
                    onPressed: _showSceneDialog,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    child: const Text('SCENES', style: TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(width: 8),

                  // レイヤー切替タブ
                  Expanded(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: FaderLayer.values.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 4),
                      itemBuilder: (context, idx) {
                        final layer = FaderLayer.values[idx];
                        final selected = _currentLayer == layer;
                        return Center(
                          child: ChoiceChip(
                            label: Text(
                              layer.label,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                                color: selected ? Colors.black : Colors.white70,
                              ),
                            ),
                            selected: selected,
                            selectedColor: Colors.cyanAccent,
                            backgroundColor: const Color(0xFF252930),
                            onSelected: (_) {
                              setState(() => _currentLayer = layer);
                              _syncCurrentView();
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),

            // ② Sends on Fader 選択バー
            if (isSofActive)
              Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                color: const Color(0xFF331D00),
                child: Row(
                  children: [
                    const Icon(Icons.call_split, color: Colors.orangeAccent, size: 16),
                    const SizedBox(width: 6),
                    const Text(
                      'SENDS ON FADER:',
                      style: TextStyle(
                        color: Colors.orangeAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: 16,
                        separatorBuilder: (_, _) => const SizedBox(width: 4),
                        itemBuilder: (context, idx) {
                          final busNum = idx + 1;
                          final isSelected = _sofBus == busNum;
                          return Center(
                            child: InkWell(
                              onTap: () {
                                setState(() => _sofBus = busNum);
                                _syncCurrentView();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: isSelected ? Colors.orangeAccent : Colors.black45,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: Colors.orangeAccent.withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Text(
                                  'BUS $busNum',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: isSelected ? Colors.black : Colors.orangeAccent,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

            // ③ メインフェーダーバンク（左8ch + 右マスター＆SoFスイッチ）
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: prefixes.map((prefix) {
                          final bool canSendToBus = isSofActive &&
                              (prefix.startsWith('/ch/') ||
                                  prefix.startsWith('/auxin/') ||
                                  prefix.startsWith('/fxrtn/'));
                          final String faderAddr = canSendToBus
                              ? '$prefix/mix/${_sofBus!.toString().padLeft(2, '0')}/level'
                              : '$prefix/mix/fader';
                          final String onAddr = '$prefix/mix/on';

                          final double val = _floats[faderAddr] ?? 0.0;
                          final double panVal = _floats['$prefix/mix/pan'] ?? 0.5;
                          final bool isOn = (_ints[onAddr] ?? 1) == 1;
                          final bool lowCutOn = (_ints['$prefix/preamp/hpon'] ?? 0) == 1;
                          final String rawName = _strings['$prefix/config/name'] ?? '';
                          final String displayName =
                              rawName.isEmpty ? _defaultChannelLabel(prefix) : rawName;
                          final int colorIdx = (_ints['$prefix/config/color'] ?? 6).clamp(0, 15);
                          final bool isSelected = _selectedChannelPrefix == prefix;

                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3.0),
                              child: _ChannelStripWidget(
                                channelNumLabel: _defaultChannelLabel(prefix),
                                displayName: displayName,
                                stripColor: canSendToBus
                                    ? Colors.orange.shade800
                                    : _x32Colors[colorIdx],
                                faderValue: val,
                                panValue: panVal,
                                showPan: !prefix.startsWith('/dca/') && !prefix.startsWith('/mtx/'),
                                lowCutActive: lowCutOn && prefix.startsWith('/ch/'),
                                isOn: isOn,
                                isSelected: isSelected,
                                isSofMode: canSendToBus,
                                dbText: _faderToDb(val),
                                onSelect: () {
                                  setState(() => _selectedChannelPrefix = prefix);
                                  _syncCurrentView();
                                },
                                onDoubleTapLabel: () {
                                  setState(() => _selectedChannelPrefix = prefix);
                                  if (!prefix.startsWith('/dca/')) _openChannelProcessorModal();
                                },
                                onToggleOn: () {
                                  final next = isOn ? 0 : 1;
                                  setState(() => _ints[onAddr] = next);
                                  _osc.sendCommand(onAddr, intVal: next);
                                },
                                onFaderChanged: (newVal) {
                                  setState(() => _floats[faderAddr] = newVal);
                                  _osc.sendCommand(faderAddr, floatVal: newVal);
                                },
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),

                    const SizedBox(width: 10),

                    // 右側：Sends on Fader トグル ＋ マスターフェーダー
                    Container(
                      width: 108,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF191C21),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSofActive
                              ? Colors.orangeAccent
                              : Colors.redAccent.withValues(alpha: 0.4),
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: ElevatedButton(
                              onPressed: () {
                                setState(() {
                                  _sofBus = isSofActive ? null : 1;
                                });
                                _syncCurrentView();
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    isSofActive ? Colors.orangeAccent : const Color(0xFF2B303A),
                                foregroundColor: isSofActive ? Colors.black : Colors.orangeAccent,
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              child: const Text(
                                'SENDS ON\nFADER',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, height: 1.1),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),

                          Expanded(
                            child: _ChannelStripWidget(
                              channelNumLabel: isSofActive ? 'BUS MASTER' : 'STEREO',
                              displayName: masterLabel,
                              stripColor:
                                  isSofActive ? Colors.orange.shade900 : Colors.red.shade900,
                              faderValue: _floats[masterFaderAddr] ?? 0.75,
                              panValue: 0.5,
                              showPan: false,
                              lowCutActive: false,
                              isOn: (_ints[masterOnAddr] ?? 1) == 1,
                              isSelected: false,
                              isSofMode: isSofActive,
                              dbText: _faderToDb(_floats[masterFaderAddr] ?? 0.75),
                              onSelect: () {},
                              onDoubleTapLabel: () {},
                              onToggleOn: () {
                                final current = (_ints[masterOnAddr] ?? 1) == 1;
                                final next = current ? 0 : 1;
                                setState(() => _ints[masterOnAddr] = next);
                                _osc.sendCommand(masterOnAddr, intVal: next);
                              },
                              onFaderChanged: (newVal) {
                                setState(() => _floats[masterFaderAddr] = newVal);
                                _osc.sendCommand(masterFaderAddr, floatVal: newVal);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelStripWidget extends StatelessWidget {
  final String channelNumLabel;
  final String displayName;
  final Color stripColor;
  final double faderValue;
  final double panValue;
  final bool showPan;
  final bool lowCutActive;
  final bool isOn;
  final bool isSelected;
  final bool isSofMode;
  final String dbText;
  final VoidCallback onSelect;
  final VoidCallback onDoubleTapLabel;
  final VoidCallback onToggleOn;
  final ValueChanged<double> onFaderChanged;

  const _ChannelStripWidget({
    required this.channelNumLabel,
    required this.displayName,
    required this.stripColor,
    required this.faderValue,
    required this.panValue,
    required this.showPan,
    required this.lowCutActive,
    required this.isOn,
    required this.isSelected,
    required this.isSofMode,
    required this.dbText,
    required this.onSelect,
    required this.onDoubleTapLabel,
    required this.onToggleOn,
    required this.onFaderChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFF232933) : const Color(0xFF1A1D22),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSelected ? Colors.cyanAccent : Colors.white10,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        children: [
          // スクリブルストリップ（タップ選択・ダブルタップで全パラメータ編集）
          GestureDetector(
            onTap: onSelect,
            onDoubleTap: onDoubleTapLabel,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              decoration: BoxDecoration(
                color: stripColor,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        channelNumLabel,
                        style: const TextStyle(fontSize: 9, color: Colors.white70),
                      ),
                      if (lowCutActive) ...[
                        const SizedBox(width: 3),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: const Text(
                            'LC',
                            style: TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                              color: Colors.orangeAccent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),

          // PANインジケーターバー
          if (showPan)
            Container(
              height: 6,
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(3),
              ),
              child: LayoutBuilder(
                builder: (_, c) {
                  final pos = (panValue.clamp(0.0, 1.0) * (c.maxWidth - 6));
                  return Stack(
                    children: [
                      Center(child: Container(width: 1, height: 6, color: Colors.white24)),
                      Positioned(
                        left: pos,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: Colors.cyanAccent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            )
          else
            const SizedBox(height: 10),

          // ON / MUTE ボタン
          SizedBox(
            width: double.infinity,
            height: 30,
            child: ElevatedButton(
              onPressed: onToggleOn,
              style: ElevatedButton.styleFrom(
                backgroundColor: isOn ? Colors.amber.shade700 : const Color(0xFF2A2E35),
                foregroundColor: isOn ? Colors.black : Colors.white38,
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: Text(
                isOn ? 'ON' : 'MUTE',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 3),

          // dB表示
          Text(
            dbText,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              color: isSofMode ? Colors.orangeAccent : Colors.white70,
            ),
          ),
          const SizedBox(height: 3),

          // マルチタッチ縦フェーダー
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final height = constraints.maxHeight;
                const knobHeight = 40.0;

                void handlePointer(double localY) {
                  final usableHeight = (height - knobHeight).clamp(1.0, double.infinity);
                  final adjustedY = (localY - knobHeight / 2).clamp(0.0, usableHeight);
                  final newVal = 1.0 - (adjustedY / usableHeight);
                  onFaderChanged(newVal);
                }

                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => handlePointer(e.localPosition.dy),
                  onPointerMove: (e) => handlePointer(e.localPosition.dy),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E1013),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(width: 3, color: Colors.white24),
                        Positioned(
                          top: (height - knobHeight) * 0.25 + knobHeight / 2,
                          left: 6,
                          right: 6,
                          child: Container(
                            height: 1.5,
                            color: isSofMode ? Colors.orangeAccent : Colors.amberAccent,
                          ),
                        ),
                        Positioned(
                          top: ((1.0 - faderValue) * (height - knobHeight))
                              .clamp(0.0, height - knobHeight),
                          child: Container(
                            width: 48,
                            height: knobHeight,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: isSofMode
                                    ? [
                                        Colors.orange.shade300,
                                        Colors.orange.shade700,
                                        Colors.orange.shade300,
                                      ]
                                    : [
                                        Colors.grey.shade300,
                                        Colors.grey.shade600,
                                        Colors.grey.shade300,
                                      ],
                              ),
                              borderRadius: BorderRadius.circular(5),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black87,
                                  blurRadius: 4,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Center(
                              child: Container(
                                width: 36,
                                height: 2,
                                color: Colors.black87,
                              ),
                            ),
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
      ),
    );
  }
}