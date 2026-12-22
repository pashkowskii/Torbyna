# GRDB with SQLCipher

A copy of [GRDB.swift](https://github.com/groue/GRDB.swift) 7.12.1. GRDB supports SQLCipher in the Swift Package Manager only through a modified `Package.swift`, so the package lives here.

- `GRDB/`, `Sources/GRDBSQLCipher/` and `LICENSE` are the original files without changes.
- `Package.swift` follows the "GRDB+SQLCipher" comments of the original and leaves out the tests.
- [SQLCipher.swift](https://github.com/sqlcipher/SQLCipher.swift) 4.22.0 is the official package by Zetetic.

To update, replace the original files with those of a newer tag and compare `Package.swift` with the new original.
