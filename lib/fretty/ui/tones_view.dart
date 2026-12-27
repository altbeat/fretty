import 'package:flutter/material.dart';

import '../amp.dart';
import '../tone.dart';
import 'add_song.dart';
import 'amp_sheet.dart';
import 'look.dart';

/// Where the list was left, kept while other pages are open.
class TonesPlace {
  final search = TextEditingController();
  bool songs = true;
  void dispose() => search.dispose();
}

/// Every tone on the phone, in two lists by letter.
class TonesView extends StatefulWidget {
  const TonesView(
      {super.key, required this.amp, required this.place, required this.onPick});
  final Amp amp;
  final TonesPlace place;
  final ValueChanged<Tone> onPick;

  @override
  State<TonesView> createState() => _TonesViewState();
}

class _TonesViewState extends State<TonesView> {
  Amp get amp => widget.amp;
  TonesPlace get place => widget.place;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final before = amp.store.songs.length;
    final added = await addSong(context, amp);
    if (!mounted) return;
    if (added != null) return widget.onPick(added);
    // after a code with many tones, show the list most of them went to
    final more = amp.store.songs.length - before;
    if (more <= 0) return;
    final amps = amp.store.songs.take(more).where((t) => t.forAmp).length;
    setState(() {
      place.songs = amps * 2 < more;
      place.search.clear();
    });
  }

  void _side(bool songs) => setState(() {
        place.songs = songs;
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  @override
  Widget build(BuildContext context) {
    final words = place.search.text.trim();
    final all = [...amp.store.all]..sort(Tone.byName);
    final amps = all.where((t) => t.forAmp).toList();
    final songs = all.where((t) => !t.forAmp).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Look.side, 4, Look.side, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmpLine(amp: amp),
          const SizedBox(height: 4),
          Row(children: [
            const Expanded(child: Text('Tones', style: Look.title)),
            TextButton(
                onPressed: _add,
                child: const Text('Add from QR',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: place.search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            style: Look.body,
            decoration: InputDecoration(
              hintText: 'Search',
              hintStyle: Look.note.copyWith(fontSize: 17),
              isDense: true,
              prefixIcon: const Icon(Icons.search, color: Look.soft),
              suffixIcon: words.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear the search',
                      onPressed: () => setState(place.search.clear),
                      icon: const Icon(Icons.close, color: Look.soft)),
            ),
          ),
          const SizedBox(height: 10),
          if (words.isEmpty) ...[
            Row(children: [
              Expanded(
                  child: Block('Amps',
                      height: 46,
                      fill: place.songs ? Fill.grey : Fill.black,
                      onTap: () => _side(false))),
              const SizedBox(width: 8),
              Expanded(
                  child: Block('Songs',
                      height: 46,
                      fill: place.songs ? Fill.black : Fill.grey,
                      onTap: () => _side(true))),
            ]),
            const SizedBox(height: 6),
            Expanded(child: _list(_grouped(place.songs ? songs : amps))),
          ] else
            Expanded(
              child: _found(amps.where((t) => t.matches(words)).toList(),
                  songs.where((t) => t.matches(words)).toList()),
            ),
        ],
      ),
    );
  }

  /// Tones of the same name share a row.
  List<List<Tone>> _grouped(List<Tone> tones) {
    final out = <List<Tone>>[];
    for (final t in tones) {
      if (out.isNotEmpty && ToneStore.sameName(out.last.first, t)) {
        out.last.add(t);
      } else {
        out.add([t]);
      }
    }
    return out;
  }

  Widget _row(List<Tone> versions) {
    final playing = versions.any((t) => t.id == amp.tone?.id);
    return SongRow(
        key: ValueKey(versions.first.id),
        title: versions.first.title,
        note: versions.length == 1
            ? versions.first.about
            : versions.map((t) => t.version).join(', '),
        playing: playing,
        onTap: () => widget.onPick(playing
            ? versions.firstWhere((t) => t.id == amp.tone?.id)
            : versions.first));
  }

  Widget _list(List<List<Tone>> tones) => Scrollbar(
        controller: _scroll,
        interactive: true,
        child: ListView.builder(
          key: PageStorageKey(place.songs ? 'songs' : 'amps'),
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: tones.length,
          itemBuilder: (_, i) => _row(tones[i]),
        ),
      );

  Widget _found(List<Tone> amps, List<Tone> songs) => ListView(
        padding: const EdgeInsets.only(top: 6, bottom: 24),
        children: [
          if (amps.isEmpty && songs.isEmpty)
            const Padding(
                padding: EdgeInsets.only(top: 20),
                child: Text('Nothing found.', style: Look.note)),
          for (final (name, list) in [('Songs', songs), ('Amps', amps)])
            if (list.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(name, style: Look.heading),
              for (final t in _grouped(list)) _row(t),
            ],
        ],
      );
}

class SongRow extends StatelessWidget {
  const SongRow(
      {super.key,
      required this.title,
      required this.note,
      required this.playing,
      required this.onTap});
  final String title, note;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Look.line))),
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Look.body),
                    if (note.isNotEmpty)
                      Text(note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Look.note),
                  ],
                ),
              ),
              if (playing)
                const Text('Playing',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Look.accent)),
            ],
          ),
        ),
      );
}
