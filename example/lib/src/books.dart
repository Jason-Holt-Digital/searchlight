import 'package:searchlight/searchlight.dart';

/// The two openly licensed books the app searches. See
/// `assets/books/ATTRIBUTION.md`.
enum Book {
  fate('fate', 'Fate Core SRD', 'assets/books/fate-core-srd.pdf'),
  srd('srd', 'SRD 5.1', 'assets/books/srd-5.1.pdf');

  const Book(this.id, this.title, this.asset);

  final String id;
  final String title;
  final String asset;

  static Book? byId(String? id) =>
      values.where((book) => book.id == id).firstOrNull;
}

/// Where the reader searches from: the [SearchContext] the picker sets.
enum Place {
  fate('Fate Core SRD'),
  srd('SRD 5.1'),
  rulebooks('Rulebooks Set'),
  library('Library');

  const Place(this.label);

  final String label;

  SearchContext get context => switch (this) {
    Place.fate => SearchContext(bookId: Book.fate.id),
    Place.srd => SearchContext(bookId: Book.srd.id),
    Place.rulebooks => SearchContext(
      setBookIds: {for (final book in Book.values) book.id},
    ),
    Place.library => SearchContext.library,
  };
}

/// The reader's own records, held in memory next to the page index.
final sampleNotes = <Map<String, Object?>>[
  {
    'id': 'note:session-3',
    'kind': 'note',
    'title': 'Session 3 recap',
    'body':
        'The party crossed the salt marsh at dusk. Mara admitted her fear of '
        'deep water, and Oskar sold us moonpetal tea for the road north.',
  },
  {
    'id': 'note:frightened',
    'kind': 'note',
    'bookId': Book.srd.id,
    'page': 358,
    'title': 'Frightened, quick reference',
    'body':
        'Disadvantage on checks and attacks while the source of fear is in '
        'sight, and the creature cannot move closer to it.',
  },
  {
    'id': 'note:compel',
    'kind': 'note',
    'bookId': Book.fate.id,
    'title': 'Compel idea for Cynere',
    'body':
        'Her fear of the harbor guild can be compelled when the debt '
        'collectors arrive at the inn.',
  },
  {
    'id': 'note:villain',
    'kind': 'note',
    'title': 'The Lantern Queen',
    'body':
        'She rules the lower city through fear and debt. Her lieutenants '
        'never travel alone.',
  },
  {
    'id': 'note:loot',
    'kind': 'note',
    'title': 'Loot to hand out',
    'body':
        'A silver compass that always points to the nearest exit, and two '
        'potions of healing.',
  },
];
