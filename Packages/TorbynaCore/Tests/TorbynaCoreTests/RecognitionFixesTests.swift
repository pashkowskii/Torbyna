import Foundation
import Testing

@testable import TorbynaCore

/// Mistakes that Vision really makes in made-up texts. The wrong words are written with Cyrillic letters.
struct RecognitionFixesTests {
    @Test(arguments: [
        ("Помилка в сервісі billing-арі та user-api", "Помилка в сервісі billing-api та user-api"),
        ("Сервіс арр-соге, у геро web-app", "Сервіс app-core, у repo web-app"),
        ("Оновили АРІ-шку, АРІ й apі.example.com", "Оновили API-шку, API й api.example.com"),
        ("Файл /vaг/log, сlassName", "Файл /var/log, className"),
        ("Kиїв, Oдеса", "Київ, Одеса"),
        ("if (a ›= b && c ‹= d) return x =› y; |/ note", "if (a >= b && c <= d) return x => y; // note"),
        ("Насос Nº7, будинки Nº12", "Насос № 7, будинки № 12"),
        ("func a() -› Int, Int →> String", "func a() -> Int, Int -> String")
    ]) func clearMistakes(line: String, right: String) {
        #expect(RecognitionFixes.fixed(line) == right)
        // The places of passwords do not move.
        #expect(line.utf16.count == right.utf16.count && RecognitionFixes.fixed(right) == right)
    }

    @Test(arguments: [
        "Calle Nº7", "Рух і хор, eco-рух, web-рух, сорт, осі, ту, та, СТО, ТОР-10, ВТС", "PDFи, PRу, URLа та SMSу, у Slackі, Dockerа",
        "Задача SHOP-1482 чекає на review від backend команди",
        "Redis та Kafka у docker о 15:00", "Він сказав: ‹так› — і пішов → далі", "|/ | feature", "номер AB1234CE, серія КС 123456",
        "Їжак, ґанок, об'єкт", "let x = a >> 2; b << 3", "", "🙂 e\u{301} İ"
    ]) func usualTextStays(line: String) {
        #expect(RecognitionFixes.fixed(line) == line)
    }
}
