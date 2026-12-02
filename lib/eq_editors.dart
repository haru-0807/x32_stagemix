import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'osc_client.dart';

/// X32 Compact チャンネルプロセッサ統合モーダル
/// タブ1: CONFIG / HA / LOWCUT / PAN / ASSIGN
/// タブ2: GATE & DYNAMICS (COMP)
/// タブ3: 4-BAND PEQ + LOWCUT ビジュアルグラフ
/// タブ4: BUS SENDS (1-16)
class ChannelProcessorSheet extends StatefulWidget {
  final X32OscClient osc;
  final String channelPrefix; // '/ch/01', '/auxin/01', '/bus/01', '/mtx/01'
  final String channelName;
  final Map<String, double> floats;
  final Map<String, int> ints;
  final Map<String, String> strings;
  final VoidCallback onSyncRequested;

  const ChannelProcessorSheet({
    super.key,
    required this.osc,
    required this.channelPrefix,
    required this.channelName,
    required this.floats,
    required this.ints,
    required this.strings,
    required this.onSyncRequested,
  });

  @override
  State<ChannelProcessorSheet> createState() => _ChannelProcessorSheetState();
}

class _ChannelProcessorSheetState extends State<ChannelProcessorSheet>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  int _selectedBand = 1; // 1 ~ 4

  static const List<Color> _bandColors = [
    Color(0xFFFF5252), // Band 1
    Color(0xFFFFAB40), // Band 2
    Color(0xFF69F0AE), // Band 3
    Color(0xFF40C4FF), // Band 4
  ];

  // X32 EQタイプ (0: LCut, 1: LShv, 2: PEQ, 3: VEQ, 4: HShv, 5: HCut)
  static const List<String> _eqTypes = ['LCut', 'LShv', 'PEQ', 'VEQ', 'HShv', 'HCut'];

  // X32 Comp Ratio 表記
  static const List<String> _compRatios = [
    '1.1:1', '1.3:1', '1.5:1', '2.0:1', '2.5:1', '3.0:1',
    '4.0:1', '5.0:1', '7.0:1', '10:1', '20:1', '100:1'
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, initialIndex: 2, vsync: this);
    _syncAllChannelParams();
  }

  void _syncAllChannelParams() {
    final p = widget.channelPrefix;
    final queries = <String>[
      '$p/config/name',
      '$p/config/color',
      '$p/mix/pan',
      '$p/mix/st',
      '$p/mix/mono',
      '$p/mix/mlevel',
      '$p/eq/on',
      for (int b = 1; b <= 4; b++) ...[
        '$p/eq/$b/type',
        '$p/eq/$b/f',
        '$p/eq/$b/g',
        '$p/eq/$b/q',
      ],
    ];

    if (p.startsWith('/ch/')) {
      final chNum = int.tryParse(p.split('/').last) ?? 1;
      final haIdx = chNum.toString().padLeft(3, '0');
      queries.addAll([
        '/headamp/$haIdx/gain',
        '/headamp/$haIdx/phantom',
        '$p/preamp/trim',
        '$p/preamp/invert',
        '$p/preamp/hpon',
        '$p/preamp/hpf',
        '$p/gate/on',
        '$p/gate/thr',
        '$p/gate/range',
        '$p/gate/attack',
        '$p/gate/release',
        '$p/dyn/on',
        '$p/dyn/thr',
        '$p/dyn/ratio',
        '$p/dyn/attack',
        '$p/dyn/release',
        '$p/dyn/mgain',
        for (int bus = 1; bus <= 16; bus++) ...[
          '$p/mix/${bus.toString().padLeft(2, '0')}/on',
          '$p/mix/${bus.toString().padLeft(2, '0')}/level',
          '$p/mix/${bus.toString().padLeft(2, '0')}/pan',
        ],
      ]);
    } else if (p.startsWith('/auxin/')) {
      queries.addAll([
        '$p/preamp/trim',
        '$p/preamp/invert',
        for (int bus = 1; bus <= 16; bus++) ...[
          '$p/mix/${bus.toString().padLeft(2, '0')}/on',
          '$p/mix/${bus.toString().padLeft(2, '0')}/level',
        ],
      ]);
    } else if (p.startsWith('/bus/')) {
      queries.addAll([
        '$p/dyn/on',
        '$p/dyn/thr',
        '$p/dyn/ratio',
        '$p/dyn/mgain',
      ]);
    }

    widget.osc.syncAddresses(queries);
  }

  void _setFloat(String addr, double val) {
    final c = val.clamp(0.0, 1.0);
    setState(() => widget.floats[addr] = c);
    widget.osc.sendCommand(addr, floatVal: c);
  }

  void _setInt(String addr, int val) {
    setState(() => widget.ints[addr] = val);
    widget.osc.sendCommand(addr, intVal: val);
  }

  // 変換ヘルパー
  double _normToFreq(double norm) => 20.0 * math.pow(1000.0, norm.clamp(0.0, 1.0));
  double _normToHpfHz(double norm) => 20.0 * math.pow(20.0, norm.clamp(0.0, 1.0)); // 20Hz~400Hz
  double _normToGainDb(double norm) => (norm.clamp(0.0, 1.0) - 0.5) * 30.0;
  double _normToQ(double norm) => 10.0 * math.pow(0.03, norm.clamp(0.0, 1.0));

  String _formatFreq(double hz) =>
      hz >= 1000 ? '${(hz / 1000).toStringAsFixed(2)} kHz' : '${hz.toStringAsFixed(0)} Hz';

  String _formatPan(double norm) {
    final v = ((norm - 0.5) * 128).round();
    if (v == 0) return 'CENTER';
    return v < 0 ? 'L${v.abs()}' : 'R$v';
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.channelPrefix;

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: Color(0xFF16191E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          // トップヘッダー＆タブバー
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.cyan.shade900,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  widget.channelName,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Colors.cyanAccent,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  indicatorColor: Colors.cyanAccent,
                  labelColor: Colors.cyanAccent,
                  unselectedLabelColor: Colors.white60,
                  tabs: const [
                    Tab(text: '1. HA / LOWCUT / PAN'),
                    Tab(text: '2. GATE / COMP'),
                    Tab(text: '3. 4-BAND PEQ'),
                    Tab(text: '4. BUS SENDS (1-16)'),
                  ],
                ),
              ),
              IconButton(
                tooltip: '卓から再同期',
                onPressed: _syncAllChannelParams,
                icon: const Icon(Icons.sync, color: Colors.white70),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(), // グラフドラッグと干渉しないようスワイプ無効化
              children: [
                _buildConfigHaLowCutPanTab(p),
                _buildGateCompTab(p),
                _buildPeqTab(p),
                _buildBusSendsTab(p),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // タブ1: Headamp Gain / +48V / Phase / LowCut (HPF) / PAN / ST & Mono Assign
  // ===========================================================================
  Widget _buildConfigHaLowCutPanTab(String p) {
    final isInputCh = p.startsWith('/ch/');
    final chNum = int.tryParse(p.split('/').last) ?? 1;
    final haIdx = chNum.toString().padLeft(3, '0');

    final double haGain = widget.floats['/headamp/$haIdx/gain'] ?? 0.25;
    final double haGainDb = -12.0 + haGain * 72.0; // -12dB ~ +60dB
    final bool phantomOn = (widget.ints['/headamp/$haIdx/phantom'] ?? 0) == 1;

    final double trimVal = widget.floats['$p/preamp/trim'] ?? 0.5;
    final double trimDb = (trimVal - 0.5) * 36.0; // -18dB ~ +18dB
    final bool phaseInvert = (widget.ints['$p/preamp/invert'] ?? 0) == 1;

    final bool lowCutOn = (widget.ints['$p/preamp/hpon'] ?? 0) == 1;
    final double lowCutNorm = widget.floats['$p/preamp/hpf'] ?? 0.25;
    final double lowCutHz = _normToHpfHz(lowCutNorm);

    final double panVal = widget.floats['$p/mix/pan'] ?? 0.5;
    final bool stAssign = (widget.ints['$p/mix/st'] ?? 1) == 1;
    final bool monoAssign = (widget.ints['$p/mix/mono'] ?? 0) == 1;
    final double monoLevel = widget.floats['$p/mix/mlevel'] ?? 0.75;

    return SingleChildScrollView(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左カラム：PREAMP / HEADAMP / LOWCUT
          Expanded(
            child: _sectionCard(
              title: 'PREAMP & LOW CUT (HPF)',
              accentColor: Colors.orangeAccent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isInputCh) ...[
                    Row(
                      children: [
                        FilterChip(
                          label: const Text('+48V PHANTOM'),
                          selected: phantomOn,
                          selectedColor: Colors.redAccent,
                          labelStyle: TextStyle(
                            color: phantomOn ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (v) => _setInt('/headamp/$haIdx/phantom', v ? 1 : 0),
                        ),
                        const SizedBox(width: 10),
                        FilterChip(
                          label: const Text('Ø PHASE INVERT'),
                          selected: phaseInvert,
                          selectedColor: Colors.amberAccent,
                          labelStyle: TextStyle(
                            color: phaseInvert ? Colors.black : Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (v) => _setInt('$p/preamp/invert', v ? 1 : 0),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _sliderRow(
                      label: 'HEADAMP GAIN: ${haGainDb >= 0 ? '+' : ''}${haGainDb.toStringAsFixed(1)} dB',
                      value: haGain,
                      color: Colors.redAccent,
                      onChanged: (v) => _setFloat('/headamp/$haIdx/gain', v),
                    ),
                  ],
                  if (p.startsWith('/ch/') || p.startsWith('/auxin/'))
                    _sliderRow(
                      label: 'DIGITAL TRIM: ${trimDb >= 0 ? '+' : ''}${trimDb.toStringAsFixed(1)} dB',
                      value: trimVal,
                      color: Colors.amberAccent,
                      onChanged: (v) => _setFloat('$p/preamp/trim', v),
                      onReset: () => _setFloat('$p/preamp/trim', 0.5),
                    ),
                  const Divider(color: Colors.white12, height: 24),
                  if (isInputCh) ...[
                    Row(
                      children: [
                        FilterChip(
                          label: Text(lowCutOn ? 'LOW CUT ON' : 'LOW CUT OFF'),
                          selected: lowCutOn,
                          selectedColor: Colors.orangeAccent,
                          labelStyle: TextStyle(
                            color: lowCutOn ? Colors.black : Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (v) => _setInt('$p/preamp/hpon', v ? 1 : 0),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '${lowCutHz.toStringAsFixed(0)} Hz (12dB/oct)',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Colors.orangeAccent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _sliderRow(
                      label: 'LOW CUT FREQ (20Hz - 400Hz)',
                      value: lowCutNorm,
                      color: Colors.orangeAccent,
                      onChanged: (v) => _setFloat('$p/preamp/hpf', v),
                    ),
                  ] else
                    const Text('※このバス/DCAにはPreamp/LowCutはありません',
                        style: TextStyle(color: Colors.white38)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),

          // 右カラム：PAN / MAIN LR / MONO(CENTER) BUS
          Expanded(
            child: _sectionCard(
              title: 'PAN & MAIN BUS ASSIGN',
              accentColor: Colors.cyanAccent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'PAN: ${_formatPan(panVal)}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.cyanAccent,
                        ),
                      ),
                      const Spacer(),
                      OutlinedButton(
                        onPressed: () => _setFloat('$p/mix/pan', 0.5),
                        child: const Text('CENTER (C)'),
                      ),
                    ],
                  ),
                  Slider(
                    value: panVal,
                    activeColor: Colors.cyanAccent,
                    onChanged: (v) => _setFloat('$p/mix/pan', v),
                  ),
                  const Divider(color: Colors.white12, height: 24),
                  Row(
                    children: [
                      FilterChip(
                        label: const Text('MAIN LR (ST) ASSIGN'),
                        selected: stAssign,
                        selectedColor: Colors.redAccent,
                        labelStyle: TextStyle(
                          color: stAssign ? Colors.white : Colors.white54,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (v) => _setInt('$p/mix/st', v ? 1 : 0),
                      ),
                      const SizedBox(width: 10),
                      FilterChip(
                        label: const Text('MONO / CENTER (M/C)'),
                        selected: monoAssign,
                        selectedColor: Colors.purpleAccent,
                        labelStyle: TextStyle(
                          color: monoAssign ? Colors.black : Colors.white54,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (v) => _setInt('$p/mix/mono', v ? 1 : 0),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _sliderRow(
                    label: 'M/C SEND LEVEL: ${(monoLevel * 100).toStringAsFixed(0)}%',
                    value: monoLevel,
                    color: Colors.purpleAccent,
                    onChanged: (v) => _setFloat('$p/mix/mlevel', v),
                    onReset: () => _setFloat('$p/mix/mlevel', 0.75),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // タブ2: GATE & DYNAMICS (COMPRESSOR)
  // ===========================================================================
  Widget _buildGateCompTab(String p) {
    final bool gateOn = (widget.ints['$p/gate/on'] ?? 0) == 1;
    final double gateThr = widget.floats['$p/gate/thr'] ?? 0.25; // -80dB ~ 0dB
    final double gateThrDb = -80.0 + gateThr * 80.0;
    final double gateRange = widget.floats['$p/gate/range'] ?? 0.5; // 3dB ~ 60dB
    final double gateRangeDb = 3.0 + gateRange * 57.0;
    final double gateRel = widget.floats['$p/gate/release'] ?? 0.4;

    final bool compOn = (widget.ints['$p/dyn/on'] ?? 0) == 1;
    final double compThr = widget.floats['$p/dyn/thr'] ?? 0.75; // -60dB ~ 0dB
    final double compThrDb = -60.0 + compThr * 60.0;
    final int ratioIdx = (widget.ints['$p/dyn/ratio'] ?? 3).clamp(0, 11);
    final double compAttack = widget.floats['$p/dyn/attack'] ?? 0.2;
    final double compRelease = widget.floats['$p/dyn/release'] ?? 0.4;
    final double compGain = widget.floats['$p/dyn/mgain'] ?? 0.0; // 0 ~ +24dB
    final double compGainDb = compGain * 24.0;

    return SingleChildScrollView(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左カラム：NOISE GATE
          if (p.startsWith('/ch/'))
            Expanded(
              child: _sectionCard(
                title: 'NOISE GATE',
                accentColor: Colors.amberAccent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FilterChip(
                      label: Text(gateOn ? 'GATE ON' : 'GATE BYPASS'),
                      selected: gateOn,
                      selectedColor: Colors.amberAccent,
                      labelStyle: TextStyle(
                        color: gateOn ? Colors.black : Colors.white70,
                        fontWeight: FontWeight.bold,
                      ),
                      onSelected: (v) => _setInt('$p/gate/on', v ? 1 : 0),
                    ),
                    const SizedBox(height: 12),
                    _sliderRow(
                      label: 'THRESHOLD: ${gateThrDb.toStringAsFixed(1)} dB',
                      value: gateThr,
                      color: Colors.amberAccent,
                      onChanged: (v) => _setFloat('$p/gate/thr', v),
                    ),
                    _sliderRow(
                      label: 'RANGE: ${gateRangeDb.toStringAsFixed(1)} dB',
                      value: gateRange,
                      color: Colors.amberAccent,
                      onChanged: (v) => _setFloat('$p/gate/range', v),
                    ),
                    _sliderRow(
                      label: 'RELEASE: ${(gateRel * 100).toStringAsFixed(0)}%',
                      value: gateRel,
                      color: Colors.amberAccent,
                      onChanged: (v) => _setFloat('$p/gate/release', v),
                    ),
                  ],
                ),
              ),
            ),
          if (p.startsWith('/ch/')) const SizedBox(width: 14),

          // 右カラム：DYNAMICS (COMPRESSOR)
          Expanded(
            child: _sectionCard(
              title: 'DYNAMICS (COMPRESSOR)',
              accentColor: Colors.lightBlueAccent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      FilterChip(
                        label: Text(compOn ? 'COMP ON' : 'COMP BYPASS'),
                        selected: compOn,
                        selectedColor: Colors.lightBlueAccent,
                        labelStyle: TextStyle(
                          color: compOn ? Colors.black : Colors.white70,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (v) => _setInt('$p/dyn/on', v ? 1 : 0),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'RATIO: ${_compRatios[ratioIdx]}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.lightBlueAccent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Ratio選択チップ
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: List.generate(_compRatios.length, (i) {
                      final sel = ratioIdx == i;
                      return ChoiceChip(
                        label: Text(_compRatios[i], style: const TextStyle(fontSize: 11)),
                        selected: sel,
                        selectedColor: Colors.lightBlueAccent,
                        labelStyle: TextStyle(color: sel ? Colors.black : Colors.white70),
                        onSelected: (_) => _setInt('$p/dyn/ratio', i),
                      );
                    }),
                  ),
                  const SizedBox(height: 10),
                  _sliderRow(
                    label: 'THRESHOLD: ${compThrDb.toStringAsFixed(1)} dB',
                    value: compThr,
                    color: Colors.lightBlueAccent,
                    onChanged: (v) => _setFloat('$p/dyn/thr', v),
                  ),
                  _sliderRow(
                    label: 'MAKEUP GAIN: +${compGainDb.toStringAsFixed(1)} dB',
                    value: compGain,
                    color: Colors.greenAccent,
                    onChanged: (v) => _setFloat('$p/dyn/mgain', v),
                    onReset: () => _setFloat('$p/dyn/mgain', 0.0),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _sliderRow(
                          label: 'ATTACK: ${(compAttack * 120).toStringAsFixed(0)} ms',
                          value: compAttack,
                          color: Colors.white70,
                          onChanged: (v) => _setFloat('$p/dyn/attack', v),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _sliderRow(
                          label: 'RELEASE: ${(5 + compRelease * 4000).toStringAsFixed(0)} ms',
                          value: compRelease,
                          color: Colors.white70,
                          onChanged: (v) => _setFloat('$p/dyn/release', v),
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

  // ===========================================================================
  // タブ3: 4-BAND PEQ + LOWCUT ビジュアルグラフ
  // ===========================================================================
  Widget _buildPeqTab(String p) {
    final bool eqOn = (widget.ints['$p/eq/on'] ?? 1) == 1;
    final bool lowCutOn = (widget.ints['$p/preamp/hpon'] ?? 0) == 1;
    final double lowCutNorm = widget.floats['$p/preamp/hpf'] ?? 0.25;
    final double lowCutHz = _normToHpfHz(lowCutNorm);

    final defaults = [0.18, 0.42, 0.65, 0.85];
    final selFreqNorm = widget.floats['$p/eq/$_selectedBand/f'] ?? defaults[_selectedBand - 1];
    final selGainNorm = widget.floats['$p/eq/$_selectedBand/g'] ?? 0.5;
    final selQNorm = widget.floats['$p/eq/$_selectedBand/q'] ?? 0.45;
    final selTypeIdx = (widget.ints['$p/eq/$_selectedBand/type'] ?? 2).clamp(0, 5);

    return Column(
      children: [
        // 上部コントロール行（横スクロール対応）
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilterChip(
                label: Text(eqOn ? 'EQ ON' : 'EQ BYPASS'),
                selected: eqOn,
                selectedColor: Colors.cyanAccent,
                labelStyle: TextStyle(
                  color: eqOn ? Colors.black : Colors.white70,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
                onSelected: (v) => _setInt('$p/eq/on', v ? 1 : 0),
              ),
              const SizedBox(width: 6),
              if (p.startsWith('/ch/')) ...[
                FilterChip(
                  label: Text('LOW CUT ${lowCutHz.toStringAsFixed(0)}Hz'),
                  selected: lowCutOn,
                  selectedColor: Colors.orangeAccent,
                  labelStyle: TextStyle(
                    color: lowCutOn ? Colors.black : Colors.white70,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                  onSelected: (v) => _setInt('$p/preamp/hpon', v ? 1 : 0),
                ),
                SizedBox(
                  width: 130,
                  child: Slider(
                    value: lowCutNorm,
                    activeColor: Colors.orangeAccent,
                    onChanged: (v) => _setFloat('$p/preamp/hpf', v),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              ...List.generate(4, (i) {
                final b = i + 1;
                final isSel = _selectedBand == b;
                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ChoiceChip(
                    label: Text('B$b'),
                    selected: isSel,
                    selectedColor: _bandColors[i],
                    labelStyle: TextStyle(
                      color: isSel ? Colors.black : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                    onSelected: (_) => setState(() => _selectedBand = b),
                  ),
                );
              }),
              const SizedBox(width: 8),
              // フィルタータイプ切替 (LCut / LShv / PEQ / VEQ / HShv / HCut)
              ...List.generate(_eqTypes.length, (tIdx) {
                final sel = selTypeIdx == tIdx;
                return Padding(
                  padding: const EdgeInsets.only(right: 3),
                  child: ChoiceChip(
                    label: Text(_eqTypes[tIdx], style: const TextStyle(fontSize: 11)),
                    selected: sel,
                    selectedColor: Colors.white,
                    labelStyle: TextStyle(color: sel ? Colors.black : Colors.white70),
                    onSelected: (_) => _setInt('$p/eq/$_selectedBand/type', tIdx),
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // 周波数グラフ本体
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;

              void handleDrag(Offset pos) {
                _setFloat('$p/eq/$_selectedBand/f', (pos.dx / w).clamp(0.0, 1.0));
                _setFloat('$p/eq/$_selectedBand/g', (1.0 - (pos.dy / h)).clamp(0.0, 1.0));
              }

              return GestureDetector(
                onPanStart: (details) {
                  double minDist = double.infinity;
                  int closest = _selectedBand;
                  for (int b = 1; b <= 4; b++) {
                    final bx = (widget.floats['$p/eq/$b/f'] ?? defaults[b - 1]) * w;
                    final by = (1.0 - (widget.floats['$p/eq/$b/g'] ?? 0.5)) * h;
                    final d = (Offset(bx, by) - details.localPosition).distance;
                    if (d < minDist) {
                      minDist = d;
                      closest = b;
                    }
                  }
                  setState(() => _selectedBand = closest);
                  handleDrag(details.localPosition);
                },
                onPanUpdate: (details) => handleDrag(details.localPosition),
                child: Container(
                  width: w,
                  height: h,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D0F12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: CustomPaint(
                    painter: _PeqCurvePainter(
                      eqOn: eqOn,
                      hpfOn: lowCutOn && p.startsWith('/ch/'),
                      hpfNorm: lowCutNorm,
                      selectedBand: _selectedBand,
                      bandFreqs: [1, 2, 3, 4]
                          .map((b) => widget.floats['$p/eq/$b/f'] ?? defaults[b - 1])
                          .toList(),
                      bandGains: [1, 2, 3, 4]
                          .map((b) => _normToGainDb(widget.floats['$p/eq/$b/g'] ?? 0.5))
                          .toList(),
                      bandQs: [1, 2, 3, 4]
                          .map((b) => _normToQ(widget.floats['$p/eq/$b/q'] ?? 0.45))
                          .toList(),
                      bandTypes: [1, 2, 3, 4]
                          .map((b) => (widget.ints['$p/eq/$b/type'] ?? 2).clamp(0, 5))
                          .toList(),
                      bandColors: _bandColors,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),

        // 下部パラメーター微調整バー
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF1F242B),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Text(
                'B$_selectedBand (${_eqTypes[selTypeIdx]})',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _bandColors[_selectedBand - 1],
                ),
              ),
              const SizedBox(width: 12),
              Text('FREQ: ${_formatFreq(_normToFreq(selFreqNorm))}',
                  style: const TextStyle(fontSize: 12)),
              Expanded(
                child: Slider(
                  value: selFreqNorm,
                  activeColor: _bandColors[_selectedBand - 1],
                  onChanged: (v) => _setFloat('$p/eq/$_selectedBand/f', v),
                ),
              ),
              Text('GAIN: ${_normToGainDb(selGainNorm).toStringAsFixed(1)} dB',
                  style: const TextStyle(fontSize: 12)),
              Expanded(
                child: Slider(
                  value: selGainNorm,
                  activeColor: _bandColors[_selectedBand - 1],
                  onChanged: (v) => _setFloat('$p/eq/$_selectedBand/g', v),
                ),
              ),
              Text('Q: ${_normToQ(selQNorm).toStringAsFixed(1)}',
                  style: const TextStyle(fontSize: 12)),
              Expanded(
                child: Slider(
                  value: selQNorm,
                  activeColor: _bandColors[_selectedBand - 1],
                  onChanged: (v) => _setFloat('$p/eq/$_selectedBand/q', v),
                ),
              ),
              OutlinedButton(
                onPressed: () => _setFloat('$p/eq/$_selectedBand/g', 0.5),
                child: const Text('0 dB'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // タブ4: BUS SENDS (1-16) 個別送り＆ON/OFF
  // ===========================================================================
  Widget _buildBusSendsTab(String p) {
    if (!p.startsWith('/ch/') && !p.startsWith('/auxin/')) {
      return const Center(
        child: Text('Bus/Matrix/DCAからのセンドはメイン画面のSends on Faderを使用してください',
            style: TextStyle(color: Colors.white54)),
      );
    }

    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        childAspectRatio: 2.3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: 16,
      itemBuilder: (context, idx) {
        final busNum = idx + 1;
        final bStr = busNum.toString().padLeft(2, '0');
        final levelAddr = '$p/mix/$bStr/level';
        final onAddr = '$p/mix/$bStr/on';
        final busName = widget.strings['/bus/$bStr/config/name'] ?? '';
        final label = busName.isEmpty ? 'BUS $bStr' : '$bStr: $busName';

        final double level = widget.floats[levelAddr] ?? 0.0;
        final bool isOn = (widget.ints[onAddr] ?? 1) == 1;

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF1E232A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: isOn ? Colors.orangeAccent.withValues(alpha: 0.4) : Colors.white10),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                  InkWell(
                    onTap: () => _setInt(onAddr, isOn ? 0 : 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isOn ? Colors.orangeAccent : Colors.grey.shade800,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        isOn ? 'ON' : 'OFF',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: isOn ? Colors.black : Colors.white54,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: 30,
                child: Slider(
                  value: level,
                  activeColor: Colors.orangeAccent,
                  onChanged: (v) => _setFloat(levelAddr, v),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionCard({
    required String title,
    required Color accentColor,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1D2128),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: accentColor),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required Color color,
    required ValueChanged<double> onChanged,
    VoidCallback? onReset,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
            const Spacer(),
            if (onReset != null)
              InkWell(
                onTap: onReset,
                child: const Text('RESET', style: TextStyle(fontSize: 11, color: Colors.cyanAccent)),
              ),
          ],
        ),
        Slider(
          value: value.clamp(0.0, 1.0),
          activeColor: color,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _PeqCurvePainter extends CustomPainter {
  final bool eqOn;
  final bool hpfOn;
  final double hpfNorm;
  final int selectedBand;
  final List<double> bandFreqs;
  final List<double> bandGains;
  final List<double> bandQs;
  final List<int> bandTypes;
  final List<Color> bandColors;

  _PeqCurvePainter({
    required this.eqOn,
    required this.hpfOn,
    required this.hpfNorm,
    required this.selectedBand,
    required this.bandFreqs,
    required this.bandGains,
    required this.bandQs,
    required this.bandTypes,
    required this.bandColors,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white10
      ..strokeWidth = 1;

    for (int i = 1; i < 6; i++) {
      final y = size.height * (i / 6);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      Paint()
        ..color = Colors.white30
        ..strokeWidth = 1.2,
    );

    const freqs = [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0];
    for (final f in freqs) {
      final norm = (math.log(f / 20.0) / math.log(1000.0)).clamp(0.0, 1.0);
      final x = norm * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    final curvePath = Path();
    const steps = 180;
    for (int s = 0; s <= steps; s++) {
      final xNorm = s / steps;
      final x = xNorm * size.width;
      double totalDb = 0.0;

      if (eqOn) {
        for (int b = 0; b < 4; b++) {
          final centerNorm = bandFreqs[b];
          final gainDb = bandGains[b];
          final q = bandQs[b];
          final type = bandTypes[b];
          final octDiff = (xNorm - centerNorm) * 10.0;
          final bw = 1.2 / math.max(0.3, q);

          if (type == 1) {
            // Low Shelf
            totalDb += gainDb / (1.0 + math.exp(octDiff * 2.5));
          } else if (type == 4) {
            // High Shelf
            totalDb += gainDb / (1.0 + math.exp(-octDiff * 2.5));
          } else if (type == 0 && xNorm < centerNorm) {
            // Low Cut
            totalDb -= (centerNorm - xNorm) * 120.0;
          } else if (type == 5 && xNorm > centerNorm) {
            // High Cut
            totalDb -= (xNorm - centerNorm) * 120.0;
          } else {
            // PEQ / VEQ
            totalDb += gainDb * math.exp(-(octDiff * octDiff) / (2 * bw * bw));
          }
        }
      }

      if (hpfOn) {
        final hpfXNorm = hpfNorm * 0.43;
        if (xNorm < hpfXNorm) {
          final diffOct = (hpfXNorm - xNorm) * 10.0;
          totalDb -= diffOct * 12.0;
        }
      }

      final yNorm = (0.5 - (totalDb / 30.0)).clamp(0.0, 1.0);
      final y = yNorm * size.height;
      if (s == 0) {
        curvePath.moveTo(x, y);
      } else {
        curvePath.lineTo(x, y);
      }
    }

    canvas.drawPath(
      curvePath,
      Paint()
        ..color = eqOn ? Colors.cyanAccent : Colors.white38
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    for (int b = 0; b < 4; b++) {
      final bx = bandFreqs[b] * size.width;
      final by = (0.5 - (bandGains[b] / 30.0)) * size.height;
      final isSel = (b + 1) == selectedBand;

      if (isSel) {
        canvas.drawCircle(
          Offset(bx, by),
          20,
          Paint()..color = bandColors[b].withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(
        Offset(bx, by),
        isSel ? 12 : 9,
        Paint()..color = bandColors[b],
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${b + 1}',
          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(bx - tp.width / 2, by - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _PeqCurvePainter oldDelegate) => true;
}

/// 31バンド GEQ（グラフィックEQ）操作モーダル
class GeqEditorSheet extends StatefulWidget {
  final X32OscClient osc;
  final Map<String, double> floats;

  const GeqEditorSheet({
    super.key,
    required this.osc,
    required this.floats,
  });

  @override
  State<GeqEditorSheet> createState() => _GeqEditorSheetState();
}

class _GeqEditorSheetState extends State<GeqEditorSheet> {
  int _fxSlot = 1; // FX 1 ~ 8

  static const List<String> _bands31 = [
    '20', '25', '31.5', '40', '50', '63', '80', '100', '125', '160',
    '200', '250', '315', '400', '500', '630', '800', '1k', '1.25k', '1.6k',
    '2k', '2.5k', '3.15k', '4k', '5k', '6.3k', '8k', '10k', '12.5k', '16k', '20k'
  ];

  @override
  void initState() {
    super.initState();
    _syncSlot();
  }

  void _syncSlot() {
    final queries = List.generate(
      31,
      (i) => '/fx/$_fxSlot/par/${(i + 1).toString().padLeft(2, '0')}',
    );
    widget.osc.syncAddresses(queries);
  }

  void _updateBand(int idx, double normVal) {
    final clamped = normVal.clamp(0.0, 1.0);
    final addr = '/fx/$_fxSlot/par/${(idx + 1).toString().padLeft(2, '0')}';
    setState(() {
      widget.floats[addr] = clamped;
    });
    widget.osc.sendCommand(addr, floatVal: clamped);
  }

  void _flattenAll() {
    for (int i = 0; i < 31; i++) {
      _updateBand(i, 0.5);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.84,
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        color: Color(0xFF171A1F),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '31-BAND GEQ',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.greenAccent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: List.generate(8, (i) {
                      final slot = i + 1;
                      final sel = _fxSlot == slot;
                      return Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: ChoiceChip(
                          label: Text('FX$slot'),
                          selected: sel,
                          selectedColor: Colors.greenAccent,
                          labelStyle: TextStyle(
                            color: sel ? Colors.black : Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                          onSelected: (_) {
                            setState(() => _fxSlot = slot);
                            _syncSlot();
                          },
                        ),
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _flattenAll,
                icon: const Icon(Icons.horizontal_rule, size: 16),
                label: const Text('FLAT (0dB)'),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final totalW = constraints.maxWidth;
                final totalH = constraints.maxHeight;
                final colW = totalW / 31;

                void handleTouch(Offset pos) {
                  final bandIdx = (pos.dx / colW).floor().clamp(0, 30);
                  final usableH = totalH - 28;
                  final val = 1.0 - ((pos.dy - 14) / usableH).clamp(0.0, 1.0);
                  _updateBand(bandIdx, val);
                }

                return GestureDetector(
                  onPanDown: (d) => handleTouch(d.localPosition),
                  onPanUpdate: (d) => handleTouch(d.localPosition),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D0F12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      children: List.generate(31, (i) {
                        final addr = '/fx/$_fxSlot/par/${(i + 1).toString().padLeft(2, '0')}';
                        final val = widget.floats[addr] ?? 0.5;
                        final db = (val - 0.5) * 30.0;

                        return Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Container(width: 1.5, color: Colors.white12),
                                    Container(height: 1, color: Colors.white24),
                                    Align(
                                      alignment: Alignment(0, 1.0 - val * 2.0),
                                      child: Container(
                                        width: colW * 0.72,
                                        height: 14,
                                        decoration: BoxDecoration(
                                          color: db.abs() < 0.3
                                              ? Colors.grey.shade400
                                              : (db > 0 ? Colors.greenAccent : Colors.amberAccent),
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                height: 22,
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: Text(
                                    _bands31[i],
                                    style: const TextStyle(fontSize: 9, color: Colors.white60),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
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