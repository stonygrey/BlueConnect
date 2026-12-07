// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

/// The signal strength of a device's latest advertisement at one moment.
final class RssiReading {
  const RssiReading(this.at, this.dbm);

  final DateTime at;
  final int dbm;

  @override
  bool operator ==(Object other) => other is RssiReading && other.at == at && other.dbm == dbm;

  @override
  int get hashCode => Object.hash(at, dbm);

  @override
  String toString() => 'RssiReading($at, $dbm)';
}

/// The signal strength of each scanned device over the last [window], which
/// the device list page draws as a graph. An instance does not change. [add]
/// returns the next one.
final class RssiHistory {
  const RssiHistory._(this.devices, this.taken);

  /// How far back the history goes. The graph is watched while a phone or a
  /// board is moved, and a minute shows that movement.
  static const window = Duration(seconds: 60);

  /// The time between readings. A device advertises about ten times a second
  /// at the default interval of 100 ms, and the graph has room for one point
  /// a second.
  static const period = Duration(seconds: 1);

  /// The bottom of the graph's scale, in dBm. A weaker reading is drawn on
  /// the baseline.
  static const weakest = -100;

  /// The top of the graph's scale, in dBm. A stronger reading is drawn at
  /// the top.
  static const strongest = -30;

  static const empty = RssiHistory._({}, null);

  /// The readings of each device by its scanner id, oldest first. A device
  /// with no reading in the window is not listed.
  final Map<String, List<RssiReading>> devices;

  /// When the latest readings were taken. It is null before the first call
  /// of [add].
  final DateTime? taken;

  /// The history at [now]. Less than [period] after the last readings, it is
  /// this instance. Otherwise each device that was heard since the last
  /// readings gets one reading, and every reading older than [window] is
  /// dropped. A device that was not heard gets none, so its line stops where
  /// its advertisements did.
  RssiHistory add(DateTime now, Iterable<({String id, int dbm, DateTime heard})> heard) {
    final taken = this.taken;
    if (taken != null && now.difference(taken) < period) return this;
    final cutoff = now.subtract(window);
    final next = <String, List<RssiReading>>{};
    for (final MapEntry(key: id, value: readings) in devices.entries) {
      final kept = [
        for (final reading in readings)
          if (!reading.at.isBefore(cutoff)) reading,
      ];
      if (kept.isNotEmpty) next[id] = kept;
    }
    for (final device in heard) {
      if (taken == null || device.heard.isAfter(taken)) {
        (next[device.id] ??= []).add(RssiReading(now, device.dbm));
      }
    }
    return RssiHistory._(Map.unmodifiable({for (final entry in next.entries) entry.key: List<RssiReading>.unmodifiable(entry.value)}), now);
  }

  /// How far down the scale [dbm] is, from 0 at [strongest] to 1 at
  /// [weakest]. A reading outside the scale is drawn at its nearer end.
  static double fromTop(int dbm) => (strongest - dbm.clamp(weakest, strongest)) / (strongest - weakest);

  /// How far along the time axis a reading taken at [at] is, from 0 at
  /// [window] before [now] to 1 at [now].
  static double across(DateTime at, DateTime now) =>
      (1 - now.difference(at).inMicroseconds / window.inMicroseconds).clamp(0.0, 1.0).toDouble();
}

/// Which devices have a coloured line in the signal strength graph, and which
/// of the [slots] colours each has. A device keeps its colour until it is
/// toggled off or its colour is taken, so the lines are not repainted when
/// another device is toggled. An instance does not change. [toggle] returns
/// the next one. The app keeps it in memory only.
final class RssiColours {
  const RssiColours._(this._coloured);

  /// How many colours there are. `rssiSeriesColours` gives each slot its
  /// colour: eight hues that stay distinct from their neighbours under the
  /// common colour vision deficiencies.
  static const slots = 8;

  static const empty = RssiColours._([]);

  /// Device id and slot, in the order the devices were coloured.
  final List<({String id, int slot})> _coloured;

  /// The device's slot, from 0, or null when its line is grey.
  int? slotOf(String id) {
    for (final entry in _coloured) {
      if (entry.id == id) return entry.slot;
    }
    return null;
  }

  /// Removes the device's colour, or gives it the lowest slot that is free.
  /// When every slot is taken, the device that was coloured first loses its
  /// colour and this device gets that slot.
  RssiColours toggle(String id) {
    if (slotOf(id) != null) {
      return RssiColours._([
        for (final entry in _coloured)
          if (entry.id != id) entry,
      ]);
    }
    if (_coloured.length == slots) {
      return RssiColours._([..._coloured.skip(1), (id: id, slot: _coloured.first.slot)]);
    }
    var free = 0;
    while (_coloured.any((entry) => entry.slot == free)) {
      free++;
    }
    return RssiColours._([..._coloured, (id: id, slot: free)]);
  }
}
