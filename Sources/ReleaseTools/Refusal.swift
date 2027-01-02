/// Why nothing was decided, in words for whoever ran it. It never quotes an argument, a listed word, a
/// pattern or what a program said: any of them can hold what is being kept out.
struct Refusal: Error, Equatable {
    let words: String
    init(_ words: String) { self.words = words }
}
