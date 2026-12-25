import 'dart:convert';

/// That of an old device, which signs its certificate and leaves out what it was asked. Signed with the key of the
/// pretended one.
final pretendedProof = base64.decode(
  'Eq4DCkgwRgIhAKncmSigRzq466sOG3bCtSn9Shi2X4bo187vyjQmlsKXAiEAgTikF8xlo0B96WvYzBQziXtiBp0xEIezTmH1IAAFLIIS4QIwgg'
  'FdMIIBBKADAgECAhQmapRVHjEYt4sUerzrzdFd0BtAmTAKBggqhkjOPQQDAjAUMRIwEAYDVQQDDAlwcmV0ZW5kZWQwIBcNMjYxMjI0MDkzNDM5'
  'WhgPMjEyNjExMzAwOTM0MzlaMBQxEjAQBgNVBAMMCXByZXRlbmRlZDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABDmnwvhbOw1Rb8SPiexUct'
  'HEpqw1oD/MgiYA5iqFn41PqJgBKgYcg30j8rEtEGVy/MZQpB9EboY9tn6RPi+0XiCjMjAwMB0GA1UdDgQWBBQ2eb2DrSGipP7BocXYtCpcolCx'
  '1TAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0cAMEQCIHk9FxrbCJqyft9xK+ETCvPNoedLd5t+r3Hfaq8gGDImAiAwNVN2MLntNFbfyl'
  'SH5ntL5ev4RbpcBKREqd4E7pMc5g==',
);
