import 'package:flutter/material.dart';

import '../../bluetooth/devices/effects/Processor.dart';
import '../../bluetooth/devices/value_formatters/SwitchFormatters.dart';
import '../../bluetooth/devices/value_formatters/TempoFormatter.dart';
import '../amp.dart';
import 'amp_sheet.dart';
import 'look.dart';

/// Every block of the tone, for when eight knobs are not enough.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.amp});
  final Amp amp;

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: Look.bars,
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: ListenableBuilder(
              listenable: amp,
              builder: (context, _) => Column(
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: Look.side),
                    child: Row(children: [
                      Transform.translate(
                        offset: const Offset(-12, 0),
                        child: IconButton(
                            tooltip: 'Back',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.arrow_back,
                                color: Look.ink)),
                      ),
                      Expanded(
                        child: Text(amp.tone?.fullName ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Look.note),
                      ),
                      _Keep(amp: amp),
                    ]),
                  ),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(Look.side, 4, Look.side,
                          24 + MediaQuery.paddingOf(context).bottom),
                      children: [
                        const Text('All settings', style: Look.title),
                        const SizedBox(height: 6),
                        for (int slot = 0; slot < Slot.names.length; slot++)
                          _Block(amp: amp, slot: slot),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Keep extends StatelessWidget {
  const _Keep({required this.amp});
  final Amp amp;

  @override
  Widget build(BuildContext context) {
    final on = amp.isChanged && !amp.busy;
    const style = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      TextButton(
          onPressed: on ? amp.undo : null,
          child: const Text('Undo', style: style)),
      TextButton(
          onPressed: on ? () => saveNow(context, amp) : null,
          child: const Text('Save', style: style)),
    ]);
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.amp, required this.slot});
  final Amp amp;
  final int slot;

  @override
  Widget build(BuildContext context) {
    final on = amp.isOn(slot);
    final fx = amp.effect(slot);
    final choices = amp.effects(slot);
    return Container(
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Look.line))),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
                child: Text(Slot.names[slot],
                    style: Look.body.copyWith(color: on ? Look.ink : Look.soft))),
            Semantics(
              label: Slot.names[slot],
              child: Switch(value: on, onChanged: (v) => amp.setOn(slot, v)),
            ),
          ]),
          if (on) ...[
            if (choices.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 4, top: 2),
                child: _Choice(
                    label: _name(fx), onTap: () => _choose(context, choices)),
              ),
            for (final p in fx.parameters) _Control(amp: amp, p: p),
          ],
        ],
      ),
    );
  }

  static String _name(Processor p) => p is Cabinet ? p.cabName : p.name;

  Future<void> _choose(BuildContext context, List<Processor> choices) async {
    final now = amp.effectIndex(slot);
    final picked = await showSheet<int>(
      context,
      (context) => ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7),
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(Look.side, 16, Look.side, 16),
          itemCount: choices.length,
          itemBuilder: (context, i) => slot == Slot.amp &&
                  i != now &&
                  Amp.leftAlone(choices[i].nuxIndex)
              ? const SizedBox()
              : InkWell(
            onTap: () => Navigator.pop(context, i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Text(_name(choices[i]),
                  style: Look.body
                      .copyWith(color: i == now ? Look.accent : Look.ink)),
            ),
          ),
        ),
      ),
    );
    if (picked != null && picked != now) amp.setEffect(slot, picked);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Look.tile,
        borderRadius: Look.radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            child: Row(children: [
              Expanded(child: Text(label, style: Look.body)),
              const Icon(Icons.expand_more, color: Look.ink),
            ]),
          ),
        ),
      );
}

class _Control extends StatelessWidget {
  const _Control({required this.amp, required this.p});
  final Amp amp;
  final Parameter p;

  String get _shown {
    final f = p.formatter;
    if (f is TempoFormatter) {
      return '${(f.percentageToTime(p.value) * 1000).round()} ms';
    }
    final label = f.toLabel(p.value);
    return label.endsWith(' %') ? label.substring(0, label.length - 2) : label;
  }

  @override
  Widget build(BuildContext context) {
    final f = p.formatter;
    if (f is SwitchFormatter) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(width: 92, child: Text(p.name, style: Look.note)),
          for (int i = 0; i < f.labelValues.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Block(f.labelValues[i],
                  height: 42,
                  fill: p.value.round() == f.midiValues[i]
                      ? Fill.black
                      : Fill.grey,
                  onTap: () =>
                      amp.setParameter(p, f.midiValues[i].toDouble())),
            ),
          ],
        ]),
      );
    }
    final min = f.min.toDouble(), max = f.max.toDouble();
    return Row(children: [
      SizedBox(
          width: 92,
          child: Text(p.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.note)),
      Expanded(
          child: Slider(
              min: min,
              max: max,
              value: p.value.clamp(min, max).toDouble(),
              semanticFormatterCallback: (_) => _shown,
              onChanged: (v) => amp.setParameter(p, v))),
      SizedBox(
          width: 68,
          child: Text(_shown,
              textAlign: TextAlign.end,
              maxLines: 1,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Look.ink))),
    ]);
  }
}
