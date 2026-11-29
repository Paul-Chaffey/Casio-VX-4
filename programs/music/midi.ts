// midi.ts - minimal Standard MIDI File reader for build.ts
//
// Reads format 0 and 1 files: note on/off, tempo changes and track names.
// Everything else (controllers, sysex, other meta events) is skipped.
// Times come out in seconds, using the file's tempo map.

export interface MidiNote {
  track: number;
  channel: number;
  pitch: number;     // MIDI note number, 60 = C4
  velocity: number;
  start: number;     // seconds
  end: number;       // seconds
}

export interface MidiTrack { index: number; name: string; notes: MidiNote[] }

export interface MidiFile {
  format: number;
  division: number;  // ticks per quarter note
  tracks: MidiTrack[];
  tempos: { tick: number; usPerQuarter: number }[];
}

export function readMidi(data: Uint8Array): MidiFile {
  let p = 0;
  const u32 = () => { const v = (data[p]! << 24 | data[p + 1]! << 16 | data[p + 2]! << 8 | data[p + 3]!) >>> 0; p += 4; return v; };
  const u16 = () => { const v = data[p]! << 8 | data[p + 1]!; p += 2; return v; };
  const tag = () => { const s = String.fromCharCode(...data.subarray(p, p + 4)); p += 4; return s; };
  const need = (n: number) => { if (p + n > data.length) throw new Error('MIDI file is truncated'); };

  need(14);
  if (tag() !== 'MThd') throw new Error('not a Standard MIDI File');
  const hdrLen = u32();
  const format = u16(), ntracks = u16(), division = u16();
  p += hdrLen - 6;
  if (division & 0x8000) throw new Error('SMPTE time division is not supported');
  if (format > 1) throw new Error(`MIDI format ${format} is not supported`);

  // Raw events with absolute ticks, per track
  type Raw = { tick: number; kind: 'on' | 'off'; ch: number; pitch: number; vel: number };
  const raw: Raw[][] = [];
  const names: string[] = [];
  const tempos: { tick: number; usPerQuarter: number }[] = [];

  for (let t = 0; t < ntracks; t++) {
    need(8);
    const id = tag(), len = u32();
    need(len);
    const end = p + len;
    if (id !== 'MTrk') { p = end; t--; continue; } // skip unknown chunks
    const ev: Raw[] = [];
    let tick = 0, status = 0, name = '';
    const vlq = () => { let v = 0, b; do { b = data[p++]!; v = v << 7 | (b & 0x7f); } while (b & 0x80 && p < end); return v; };
    while (p < end) {
      tick += vlq();
      let s = data[p]!;
      if (s & 0x80) p++; else s = status; // running status
      if (s === 0xff) {
        const type = data[p++]!, l = vlq();
        if (type === 0x51 && l === 3) tempos.push({ tick, usPerQuarter: data[p]! << 16 | data[p + 1]! << 8 | data[p + 2]! });
        if (type === 0x03 && !name) name = String.fromCharCode(...data.subarray(p, p + l)).trim();
        p += l;
        if (type === 0x2f) break;
        continue;
      }
      if (s === 0xf0 || s === 0xf7) { p += vlq(); continue; }
      status = s;
      const hi = s & 0xf0, ch = s & 0x0f;
      if (hi === 0x80 || hi === 0x90) {
        const pitch = data[p++]!, vel = data[p++]!;
        ev.push({ tick, kind: hi === 0x90 && vel > 0 ? 'on' : 'off', ch, pitch, vel });
      } else if (hi === 0xc0 || hi === 0xd0) p += 1;
      else p += 2;
    }
    p = end;
    raw.push(ev);
    names.push(name);
  }

  // Tempo map: ticks -> seconds
  tempos.sort((a, b) => a.tick - b.tick);
  if (!tempos.length || tempos[0]!.tick > 0) tempos.unshift({ tick: 0, usPerQuarter: 500000 });
  const segs: { tick: number; sec: number; spt: number }[] = [];
  let sec = 0;
  tempos.forEach((tp, i) => {
    if (i > 0) { const prev = segs[segs.length - 1]!; sec = prev.sec + (tp.tick - prev.tick) * prev.spt; }
    segs.push({ tick: tp.tick, sec, spt: tp.usPerQuarter / 1e6 / division });
  });
  const toSec = (tick: number) => {
    let s = segs[0]!;
    for (const g of segs) if (g.tick <= tick) s = g; else break;
    return s.sec + (tick - s.tick) * s.spt;
  };

  const tracks: MidiTrack[] = raw.map((ev, index) => {
    ev.sort((a, b) => a.tick - b.tick || (a.kind === 'off' ? -1 : 1));
    const open = new Map<number, Raw[]>();
    const notes: MidiNote[] = [];
    for (const e of ev) {
      const key = e.ch << 8 | e.pitch;
      if (e.kind === 'on') { if (!open.has(key)) open.set(key, []); open.get(key)!.push(e); continue; }
      const on = open.get(key)?.shift();
      if (on) notes.push({ track: index, channel: e.ch, pitch: e.pitch, velocity: on.vel, start: toSec(on.tick), end: toSec(e.tick) });
    }
    notes.sort((a, b) => a.start - b.start || b.pitch - a.pitch);
    return { index, name: names[index]!, notes };
  });

  return { format, division, tracks, tempos };
}

export function noteName(pitch: number): string {
  return ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'][pitch % 12]! + (Math.floor(pitch / 12) - 1);
}

export const midiFreq = (pitch: number) => 440 * 2 ** ((pitch - 69) / 12);
