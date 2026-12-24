import 'certificate.dart';
import 'device_proof.dart';
import 'digest.dart';
import 'google_roots.dart';

/// What came out when somebody looked whether a device is a real Chromecast.
enum ProofFinding {
  /// Its certificate goes back to Google, and it signed for this line.
  genuine,

  /// The same, but the time of a certificate is over, or the clock here is wrong. Google let those of millions of real
  /// devices run out in March 2025, and its own code looks past that.
  outdated,

  /// Its certificate does not go back to Google.
  unknown,

  /// Signed something else than this line, or with another key than that of its certificate.
  forged,

  /// Signed for somebody else, or at another time.
  copied,

  /// Nobody can read it.
  damaged,
}

/// How many certificates may come with that of a device. Known ones have one or two.
const _mostSigners = 5;

/// How much longer the certificate of a line may last. Open Screen allows no more than that either.
const _lineLimit = Duration(days: 4);

/// Looks whether [proof] shows a real Chromecast, by the rules of Open Screen, which is Google's own code for casting.
/// [now] is best what a server says, because the clock of a device may be wrong.
///
/// Whoever stands between this app and a real device has a line with another certificate, and that is what a device signs.
/// Certificates that Google has called back are not looked for: whoever has one leaves out the list that says so, and
/// Open Screen goes on without it too.
ProofFinding checkProof(DeviceProof proof, {required DateTime now, List<Certificate>? roots}) {
  try {
    final device = Certificate.read(proof.certificate);
    final signers = [for (final signer in proof.signers) Certificate.read(signer)];
    final standing = findStanding(device, signers: signers, now: now, roots: roots ?? googleRoots);
    if (standing == ProofFinding.unknown) {
      return standing;
    }

    final digest = proof.isSha256 ? Digest.sha256 : Digest.sha1;
    if (!device.hasSigned(proof.signed, signature: proof.signature, digest: digest)) {
      return ProofFinding.forged;
    }

    return _isForUs(proof, now) ? standing : ProofFinding.copied;
  } on FormatException {
    return ProofFinding.damaged;
  }
}

/// Whether [device] goes back to one of [roots]: [ProofFinding.genuine], [ProofFinding.outdated] or
/// [ProofFinding.unknown]. The dates of the roots do not count, because Open Screen goes on with them after their time.
ProofFinding findStanding(
  Certificate device, {
  required List<Certificate> signers,
  required DateTime now,
  required List<Certificate> roots,
}) {
  if (!device.maySign || signers.length > _mostSigners) {
    return ProofFinding.unknown;
  }

  // No signature is looked at twice, because a stranger can send some that all sign for each other to keep us busy.
  final issuers = {
    for (final one in [device, ...signers])
      one: [
        for (final other in [...roots, ...signers])
          if (other != one && one.isIssuedBy(other)) other,
      ],
  };
  final ways = [
    for (final way in _findWays([device], issuers))
      if (_isAllowed(way)) way,
  ];
  if (ways.isEmpty) {
    return ProofFinding.unknown;
  }

  // The last is the root.
  bool isCurrent(List<Certificate> way) => way.sublist(0, way.length - 1).every((one) => one.isCurrent(now));
  return ways.any(isCurrent) ? ProofFinding.genuine : ProofFinding.outdated;
}

/// All that [way] can become until it ends with a root, which is not among those that [issuers] tells about.
Iterable<List<Certificate>> _findWays(List<Certificate> way, Map<Certificate, List<Certificate>> issuers) sync* {
  final next = issuers[way.last];
  if (next == null) {
    yield way;
    return;
  }

  for (final issuer in next) {
    if (!way.contains(issuer)) {
      yield* _findWays([...way, issuer], issuers);
    }
  }
}

bool _isAllowed(List<Certificate> way) => way.skip(1).indexed.every((issuer) => issuer.$2.mayIssue(below: issuer.$1));

/// Devices that are too old for a question leave it out. Then only a line that was made lately can be theirs.
bool _isForUs(DeviceProof proof, DateTime now) {
  if (proof.answeredQuestion?.isNotEmpty ?? false) {
    return proof.answersQuestion;
  }

  final line = Certificate.read(proof.lineCertificate);
  return line.isCurrent(now) && !line.until.isAfter(now.add(_lineLimit));
}
