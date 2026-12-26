// Reescrito pelo workflow a cada build. Estes valores só aparecem se o
// passo "Carimbar a versao" não rodar — ou se alguém compilar à mão.
enum BuildInfo {
    static let commit = "sem carimbo"
    static let date   = "?"
    static let run    = "0"
}
