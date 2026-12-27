const specialReleaseTypes = <String, String>{
  'live': 'Live',
  'remix': 'Remix',
  'compilation': 'Compilation',
  'soundtrack': 'Soundtrack',
  'dj-mix': 'DJ Mix',
  'demo': 'Demo',
  'interview': 'Interview',
  'spokenword': 'Spoken Word',
  'audiobook': 'Audiobook',
  'broadcast': 'Broadcast',
  'other': 'Other',
};

final releaseTypeOptions = <String>[
  'Album',
  'EP',
  'Single',
  ...specialReleaseTypes.values,
];

bool isMixtape(String? value) => switch (value?.trim().toLowerCase()) {
  'mixtape' || 'mixtape/street' => true,
  _ => false,
};

String? normalizeReleaseType(String? value) =>
    isMixtape(value) ? 'Album' : value;
