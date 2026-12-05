import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

// Three beats fit inside the server's 90s lock, so two lost beats survive.
const Duration kBandBeat = Duration(seconds: 30);

// Poll fast while somebody else is building, slow otherwise.
const Duration kWatchingPoll = Duration(seconds: 10);

const Duration kRestingPoll = Duration(seconds: 60);

// No pointer or key for this long: a page left open stops reading until somebody comes back.
const Duration kIdleAfter = Duration(minutes: 10);

// Runs only while the calendar is shown, the app foregrounded and somebody using it, so an abandoned lock expires.
class CalendarBandWatch
{
  final Future<void> Function() beat;

  final Future<void> Function() poll;

  // Reads the locks only: cheap enough to tell within seconds that somebody began building.
  final Future<void> Function() glance;

  // Another tab released a band; locks are per account, so it may be the one this tab edits.
  // A beat never retakes it: it only tells this tab, and its next change takes it back.
  final Listenable releasedElsewhere;

  CalendarBandWatch({
    required this.beat,
    required this.poll,
    required this.glance,
    required this.releasedElsewhere,
  });

  Timer? _beating;
  Timer? _polling;
  Timer? _glancing;

  AppLifecycleListener? _lifecycle;

  Timer? _idle;

  bool _shown = false;
  bool _inFront = true;
  bool _attended = true;
  bool _holding = false;
  bool _watching = false;

  bool get holdsTheBand => _holding;

  void start()
  {
    _lifecycle = AppLifecycleListener(
      onShow: () => _say(inFront: true),
      onHide: () => _say(inFront: false),
    );

    // Anywhere in the app: a hover, a scroll or a key is somebody there.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_heardPointer);
    HardwareKeyboard.instance.addHandler(_heardKey);
    _idle = Timer(kIdleAfter, _unattended);

    releasedElsewhere.addListener(_askWhoHoldsIt);
  }

  void dispose()
  {
    _beating?.cancel();
    _polling?.cancel();
    _glancing?.cancel();
    _idle?.cancel();

    if (_lifecycle != null)
    {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_heardPointer);
      HardwareKeyboard.instance.removeHandler(_heardKey);
    }

    _lifecycle?.dispose();
    releasedElsewhere.removeListener(_askWhoHoldsIt);
  }

  void _askWhoHoldsIt()
  {
    if (_awake && _holding)
    {
      unawaited(beat());
    }
  }

  void _say({required bool inFront})
  {
    _wake(() => _inFront = inFront);
  }

  void _heardPointer(PointerEvent event)
  {
    _heard();
  }

  // Never handles the key: it only listens.
  bool _heardKey(KeyEvent event)
  {
    _heard();

    return false;
  }

  void _heard()
  {
    _idle?.cancel();
    _idle = Timer(kIdleAfter, _unattended);

    if (!_attended)
    {
      _wake(() => _attended = true);
    }
  }

  void _unattended()
  {
    _attended = false;
    _sync();
  }

  // Back awake: the timers restart from zero, so what changed meanwhile is read now.
  void _wake(VoidCallback change)
  {
    final bool wasAwake = _awake;

    change();
    _sync();

    if (_awake && !wasAwake)
    {
      unawaited(poll());
    }
  }

  void shows(bool shown)
  {
    _shown = shown;
    _sync();
  }

  // Derived from the lock list, never remembered: only a write takes a band, so locks are the truth.
  void says({required bool holding, required bool watching})
  {
    if (_holding == holding && _watching == watching)
    {
      return;
    }

    _holding = holding;
    _watching = watching;
    _sync();
  }

  bool get _awake => _shown && _inFront && _attended;

  void _sync()
  {
    _beating?.cancel();
    _beating = _awake && _holding ? Timer.periodic(kBandBeat, (_) => beat()) : null;

    _polling?.cancel();
    _polling = _awake
        ? Timer.periodic(_watching ? kWatchingPoll : kRestingPoll, (_) => poll())
        : null;

    // A holder hears of its lock from the beat, a watcher from the poll.
    _glancing?.cancel();
    _glancing = _awake && !_holding && !_watching ? Timer.periodic(kWatchingPoll, (_) => glance()) : null;
  }
}
