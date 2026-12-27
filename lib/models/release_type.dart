const specialReleaseTypes = <String, String>{
  'live': 'Live',
  'remix': 'Remix',
  'compilation': 'Compilation',
  'soundtrack': 'Soundtrack',
  'dj-mix': 'DJ Mix',
  'mixtape/street': 'Mixtape',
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
