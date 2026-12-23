import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../preferences.dart';

/// A stretch of a video with a purpose, such as the intro.
class Segment {
  const Segment({required this.type, required this.start, required this.end, this.isGuessed = false});

  final MediaSegmentType type;
  final Duration start;
  final Duration end;

  /// Only the name of a chapter says so, which can mean something else. Nothing is passed over for that unasked.
  final bool isGuessed;

  bool contains(Duration position) => start <= position && position < end;

  /// Whether nothing worth seeing comes after it.
  bool isLastOf(Duration duration) => type == MediaSegmentType.outro && end >= duration - closingMargin;
}

/// Something to say yes to at this moment.
sealed class Offer {
  const Offer();
}

class SkipOffer extends Offer {
  const SkipOffer(this.segment);

  final Segment segment;

  @override
  bool operator ==(Object other) => other is SkipOffer && other.segment == segment;

  @override
  int get hashCode => segment.hashCode;
}

/// The rest of this video, in favour of the next one.
class NextOffer extends Offer {
  const NextOffer(this.item, {required this.secondsLeft});

  final BaseItemDto item;

  /// Until it starts by itself. Null when it waits to be asked.
  final int? secondsLeft;

  @override
  bool operator ==(Object other) => other is NextOffer && other.item.id == item.id && other.secondsLeft == secondsLeft;

  @override
  int get hashCode => Object.hash(item.id, secondsLeft);
}

/// More time before the sleep timer stops what plays.
class SleepOffer extends Offer {
  const SleepOffer({required this.secondsLeft});

  final int secondsLeft;

  @override
  bool operator ==(Object other) => other is SleepOffer && other.secondsLeft == secondsLeft;

  @override
  int get hashCode => secondsLeft.hashCode;
}

/// Follows the position through one video, and knows what could be passed over there.
class OfferWatch {
  OfferWatch(this._person);

  final PersonPreferences _person;

  /// Each only once, however many detectors found it.
  List<Segment> get segments => _segments;
  List<Segment> _segments = const [];
  Segment? _current;

  /// What someone went back into.
  Segment? _wanted;
  Duration? _last;
  bool _isSkipHidden = false;
  bool _isNextHidden = false;
  bool _hasOfferedNext = false;

  /// For a new video, or another version of it.
  void begin([List<Segment> segments = const []]) {
    _segments = _join(segments);
    _current = _wanted = null;
    _last = null;
    _isSkipHidden = _isNextHidden = _hasOfferedNext = false;
  }

  /// Two detectors on a server find the same intro, and hardly ever agree about the second it starts.
  static List<Segment> _join(List<Segment> segments) {
    final joined = <Segment>[];
    for (final segment in [...segments]..sort((a, b) => a.start.compareTo(b.start))) {
      final same = joined.lastIndexWhere((other) => other.type == segment.type);
      if (same < 0 || joined[same].end < segment.start) {
        joined.add(segment);
        continue;
      }

      final Segment(:type, :start, :end, :isGuessed) = joined[same];
      joined[same] = Segment(
        type: type,
        start: start,
        end: end > segment.end ? end : segment.end,
        isGuessed: isGuessed,
      );
    }
    return joined;
  }

  /// Puts away what is offered now. The next episode is then not offered again during this video.
  void dismiss(Offer offer) => offer is NextOffer ? _isNextHidden = true : _isSkipHidden = true;

  /// Tells where someone goes. Players may begin a little before that, and so outside of the segment that is there.
  void jump({required Duration from, required Duration to}) {
    final found = _find(to);
    _wanted = to < from || found == _wanted ? found : null;
  }

  Segment? _find(Duration position) => _segments.where((segment) => segment.contains(position)).lastOrNull;

  /// What to offer at this position, or what to pass over without asking. While others are
  /// watching too, nobody's settings skip for everyone, so [isShared] only offers.
  ({Offer? offer, Segment? skipped}) follow(
    Duration position, {
    required Duration duration,
    required bool isEpisode,
    NextOffer? next,
    bool isShared = false,
  }) {
    final found = _find(position);
    final last = _last;
    // Someone who goes back into a segment wants to see it.
    final hasEntered = found != null && found != _current && found != _wanted && (last == null || last <= found.start);
    _isSkipHidden = _isSkipHidden && found == _current;
    _current = found;
    _last = position;

    final action = found == null ? SegmentAction.none : _person.segmentAction(found.type).value;
    final isSkipped = action == SegmentAction.skip && !found!.isGuessed && found.end - found.start >= shortestSkip;
    if (hasEntered && !isShared && isSkipped) {
      return (offer: null, skipped: found);
    }

    final isClosing = action != SegmentAction.none && found!.isLastOf(duration);
    if (next != null && (isClosing || (isEpisode && _isNearEnd(position, duration)))) {
      _hasOfferedNext = !_isNextHidden;
      return (offer: _isNextHidden ? null : next, skipped: null);
    }

    final isWorthOffering = action != SegmentAction.none && found!.end - position >= shortestOffer;
    return (offer: isWorthOffering && !_isSkipHidden ? SkipOffer(found) : null, skipped: null);
  }

  bool _isNearEnd(Duration position, Duration duration) {
    final left = duration - position;
    final lead = nextOfferLeads.where((step) => duration >= step.length).lastOrNull?.lead;
    return lead != null && left <= lead && (left >= shortestNextOffer || _hasOfferedNext);
  }
}
