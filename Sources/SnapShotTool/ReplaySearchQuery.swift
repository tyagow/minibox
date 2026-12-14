import Foundation

/// A family of apps a person names by what they do: "no terminal", "no site", "a planilha".
struct ReplayAppFamily: Sendable, Equatable {
    let name: String
    let bundles: [String]
    /// Folded words of app names.
    let appWords: [String]
    /// Folded words that, in a window title, also mean this family (Google Sheets in a browser is a spreadsheet).
    let titleWords: [String]

    func matches(bundleID: String, appName: String, titleWords title: Set<String>) -> Bool {
        let bundle = bundleID.lowercased()
        if bundles.contains(where: { bundle == $0.lowercased() || bundle.hasPrefix($0.lowercased() + ".") }) { return true }
        let app = Set(ReplaySearchText.tokens(appName))
        if appWords.contains(where: app.contains) { return true }
        return titleWords.contains(where: title.contains)
    }

    static let terminal = Self(name: "terminal", bundles: ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper"],
        appWords: ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper"], titleWords: [])
    static let browser = Self(name: "navegador", bundles: ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser",
        "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.kagi.kagimacOS"],
        appWords: ["chrome", "safari", "arc", "firefox", "edge", "brave", "opera", "orion"], titleWords: [])
    static let spreadsheet = Self(name: "planilha", bundles: ["com.apple.iWork.Numbers", "com.microsoft.Excel"],
        appWords: ["numbers", "excel"], titleWords: ["sheets", "planilhas", "planilha", "spreadsheet", "xlsx", "csv", "numbers", "excel"])
    static let editor = Self(name: "editor", bundles: ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "dev.zed.Zed", "com.sublimetext.4", "com.jetbrains"],
        appWords: ["xcode", "code", "vscode", "cursor", "zed", "sublime", "intellij", "pycharm", "webstorm"], titleWords: [])
    static let mail = Self(name: "e-mail", bundles: ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.superhuman.electron"],
        appWords: ["mail", "outlook", "spark", "superhuman", "mimestream"], titleWords: ["gmail", "inbox", "entrada", "outlook"])
    static let chat = Self(name: "mensagens", bundles: ["com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "com.hnc.Discord",
        "ru.keepcoder.Telegram", "com.apple.MobileSMS"], appWords: ["slack", "whatsapp", "discord", "telegram", "messages", "mensagens"], titleWords: [])
    static let meeting = Self(name: "reunião", bundles: ["us.zoom.xos", "com.microsoft.teams2", "com.apple.FaceTime"],
        appWords: ["zoom", "teams", "facetime"], titleWords: ["meet", "zoom", "reuniao", "meeting"])

    /// Words that name a family.
    static let byWord: [String: ReplayAppFamily] = {
        var map: [String: ReplayAppFamily] = [:]
        for word in ["terminal", "terminais", "console", "shell", "bash", "zsh", "iterm", "iterm2", "warp", "ghostty"] { map[word] = terminal }
        for word in ["navegador", "browser", "site", "sites", "pagina", "paginas", "web", "internet", "loja", "website", "page", "webpage"] { map[word] = browser }
        for word in ["planilha", "planilhas", "spreadsheet", "spreadsheets", "sheet", "sheets", "excel", "numbers"] { map[word] = spreadsheet }
        for word in ["editor", "ide", "xcode", "vscode", "cursor"] { map[word] = editor }
        for word in ["email", "emails", "mail", "gmail", "outlook", "inbox"] { map[word] = mail }
        for word in ["slack", "whatsapp", "discord", "telegram"] { map[word] = chat }
        for word in ["reuniao", "reunioes", "meeting", "zoom", "teams", "chamada", "call"] { map[word] = meeting }
        return map
    }()

    /// Single apps a person names: "no Chrome" means Chrome, not any browser.
    static let byAppName: [String: ReplayAppFamily] = [
        "chrome": Self(name: "Chrome", bundles: ["com.google.Chrome"], appWords: ["chrome"], titleWords: []),
        "safari": Self(name: "Safari", bundles: ["com.apple.Safari"], appWords: ["safari"], titleWords: []),
        "arc": Self(name: "Arc", bundles: ["company.thebrowser.Browser"], appWords: ["arc"], titleWords: []),
        "firefox": Self(name: "Firefox", bundles: ["org.mozilla.firefox"], appWords: ["firefox"], titleWords: []),
        "slack": Self(name: "Slack", bundles: ["com.tinyspeck.slackmacgap"], appWords: ["slack"], titleWords: []),
        "xcode": Self(name: "Xcode", bundles: ["com.apple.dt.Xcode"], appWords: ["xcode"], titleWords: []),
        "figma": Self(name: "Figma", bundles: ["com.figma.Desktop"], appWords: ["figma"], titleWords: ["figma"]),
        "notion": Self(name: "Notion", bundles: ["notion.id"], appWords: ["notion"], titleWords: ["notion"]),
        "finder": Self(name: "Finder", bundles: ["com.apple.finder"], appWords: ["finder"], titleWords: []),
        "whatsapp": Self(name: "WhatsApp", bundles: ["net.whatsapp.WhatsApp"], appWords: ["whatsapp"], titleWords: ["whatsapp"]),
        "excel": Self(name: "Excel", bundles: ["com.microsoft.Excel"], appWords: ["excel"], titleWords: []),
        "numbers": Self(name: "Numbers", bundles: ["com.apple.iWork.Numbers"], appWords: ["numbers"], titleWords: [])
    ]
}

/// What a sentence typed in the Replay search asks for.
struct ReplaySearchQuery: Sendable, Equatable {
    enum Signal: Sendable, Equatable {
        case tint(ReplaySearchTint)
        case price
    }

    /// One idea of the query: the word typed, its other spellings and languages, and maybe something to see.
    struct Concept: Sendable, Equatable {
        let word: String
        var synonyms: [String] = []
        var signal: Signal?
        /// The word was the last one typed and may still be growing ("orçam").
        var isPartial = false
        /// Words that, in a window title, satisfy the concept well ("pull request" for "PR").
        var titleWords: [String] = []
    }

    struct AppRequirement: Sendable, Equatable {
        let family: ReplayAppFamily
        /// "no Chrome", "no terminal": a place was named. Moments elsewhere drop out when any moment is there.
        let isExplicit: Bool
    }

    enum Time: Sendable, Equatable {
        /// "há 3 minutos": around this instant, give or take.
        case around(TimeInterval, tolerance: TimeInterval)
        /// "nos últimos 5 minutos".
        case within(TimeInterval)
    }

    struct Anchor: Sendable, Equatable {
        let isBefore: Bool
        let concepts: [Concept]
        let apps: [AppRequirement]
    }

    var concepts: [Concept] = []
    var apps: [AppRequirement] = []
    var time: Time?
    var anchor: Anchor?
    /// "quando abri…": the moment something appeared, not the moment it was still there.
    var wantsFirstAppearance = false

    var isEmpty: Bool { concepts.isEmpty && apps.isEmpty && time == nil && anchor == nil }

    // MARK: Reading the sentence

    static func parse(_ text: String) -> ReplaySearchQuery {
        let endsWithSpace = text.last?.isWhitespace ?? false
        var words = ReplaySearchText.tokens(text)
        var query = ReplaySearchQuery()
        query.time = takeTime(&words)
        if let split = words.firstIndex(where: { anchorWords.keys.contains($0) }) {
            var rest = Array(words[(split + 1)...])
            while let first = rest.first, articles.contains(first) { rest.removeFirst() }
            let isBefore = anchorWords[words[split]] ?? true
            var anchorWordsLeft = rest
            let apps = takeApps(&anchorWordsLeft)
            let concepts = makeConcepts(anchorWordsLeft, partialLast: !endsWithSpace)
            if !concepts.isEmpty || !apps.isEmpty {
                query.anchor = Anchor(isBefore: isBefore, concepts: concepts, apps: apps)
                words = Array(words[..<split])
            }
        }
        if words.contains(where: openedWords.contains) {
            query.wantsFirstAppearance = true
            words.removeAll { openedWords.contains($0) }
        }
        query.apps = takeApps(&words)
        query.concepts = makeConcepts(words, partialLast: !endsWithSpace && query.anchor == nil)
        return query
    }

    private static let articles: Set<String> = ["o", "a", "os", "as", "do", "da", "dos", "das", "de", "the", "that"]
    /// The word that splits "X antes do Y": true for before.
    private static let anchorWords: [String: Bool] = ["antes": true, "before": true, "depois": false, "after": false, "apos": false]
    private static let openedWords: Set<String> = ["abri", "abriu", "abrir", "abrindo", "aberto", "aberta", "abriram", "opened", "open", "opening",
                                                   "apareceu", "appeared", "comecou", "started"]
    private static let prepositions: Set<String> = ["no", "na", "nos", "nas", "em", "pelo", "pela", "in", "on", "at", "using", "from", "within", "inside", "dentro"]

    /// "no Chrome", "no terminal", "site": apps and families. An app word right after "no/na/in/on" is explicit.
    private static func takeApps(_ words: inout [String]) -> [AppRequirement] {
        var apps: [AppRequirement] = []
        var kept: [String] = []
        for (index, typed) in words.enumerated() {
            let word = corrected(typed, among: appVocabulary)
            let explicit = index > 0 && prepositions.contains(words[index - 1])
            if let app = ReplayAppFamily.byAppName[word] {
                apps.append(.init(family: app, isExplicit: true))
            } else if let family = ReplayAppFamily.byWord[word] {
                apps.append(.init(family: family, isExplicit: explicit))
            } else {
                kept.append(word)
            }
        }
        words = kept
        return apps
    }

    private static func makeConcepts(_ words: [String], partialLast: Bool) -> [Concept] {
        var concepts: [Concept] = []
        var seen = Set<String>()
        var index = 0
        while index < words.count {
            let word = words[index]
            defer { index += 1 }
            // "pull request" is one idea.
            if word == "pull", index + 1 < words.count, words[index + 1].hasPrefix("req") {
                index += 1
                if seen.insert("pr").inserted { concepts.append(pullRequest) }
                continue
            }
            if word == "pr" || word == "prs" || word == "pullrequest" {
                if seen.insert("pr").inserted { concepts.append(pullRequest) }
                continue
            }
            guard !stopwords.contains(word), word.count > 1 || word.allSatisfy(\.isNumber), seen.insert(word).inserted else { continue }
            var concept = Concept(word: word)
            // "vermleho" is still red, "orcamneto" still a budget: the ideas the search knows forgive one typo.
            let known = corrected(word, among: intentVocabulary)
            if let tint = colors[known] {
                concept.signal = .tint(tint)
                concept.synonyms = colorWords[tint] ?? []
            } else if priceWords.contains(known) {
                concept.signal = .price
                concept.synonyms = lexicon["preco"] ?? []
            } else if let synonyms = lexicon[known] {
                concept.synonyms = synonyms + (known == word ? [] : [known])
            }
            concepts.append(concept)
        }
        if partialLast, var last = concepts.popLast() {
            if words.last == last.word { last.isPartial = true }
            concepts.append(last)
        }
        return concepts
    }

    /// The word itself when known, else the one known word a typo away (words of 5 letters or more).
    static func corrected(_ word: String, among vocabulary: Set<String>) -> String {
        guard !vocabulary.contains(word), word.count >= 5, !word.allSatisfy(\.isNumber) else { return word }
        let typed = Array(word.utf8)
        let limit = word.count >= 8 ? 2 : 1
        var best: (word: String, distance: Int)?
        for candidate in vocabulary where abs(candidate.count - word.count) <= limit {
            let distance = ReplaySearchText.distance(typed, Array(candidate.utf8), limit: limit)
            if distance <= limit, distance < (best?.distance ?? .max) { best = (candidate, distance) }
        }
        return best?.word ?? word
    }

    private static let appVocabulary = Set(ReplayAppFamily.byWord.keys).union(ReplayAppFamily.byAppName.keys)
    private static let intentVocabulary = Set(colors.keys).union(priceWords).union(lexicon.keys)

    private static let pullRequest = Concept(word: "pr", synonyms: ["pull", "request", "requests", "pr", "merge", "github"],
                                             titleWords: ["pull", "request", "github", "pr"])

    // MARK: Time words

    private static let numbers: [String: Double] = [
        "um": 1, "uma": 1, "one": 1, "a": 1, "an": 1, "dois": 2, "duas": 2, "two": 2, "tres": 3, "three": 3,
        "quatro": 4, "four": 4, "cinco": 5, "five": 5, "seis": 6, "six": 6, "sete": 7, "seven": 7, "oito": 8, "eight": 8,
        "nove": 9, "nine": 9, "dez": 10, "ten": 10, "quinze": 15, "fifteen": 15, "vinte": 20, "twenty": 20,
        "trinta": 30, "thirty": 30, "meia": 0.5, "half": 0.5, "alguns": 3, "algumas": 3, "few": 3, "uns": 3, "umas": 3
    ]

    private static func unit(_ word: String) -> Double? {
        switch word {
        case "s", "seg", "segs", "segundo", "segundos", "sec", "secs", "second", "seconds": 1
        case "m", "min", "mins", "minuto", "minutos", "minute", "minutes", "minutinho", "minutinhos": 60
        case "h", "hr", "hrs", "hora", "horas", "hour", "hours": 3600
        default: nil
        }
    }

    /// Finds and removes the time words. Returns what they ask for.
    private static func takeTime(_ words: inout [String]) -> Time? {
        let joined = " " + words.joined(separator: " ") + " "
        let recentPhrases = [" agora ha pouco ", " agora pouco ", " ha pouco ", " agorinha ", " agora mesmo ", " pouco tempo atras ",
                             " just now ", " a moment ago ", " moments ago ", " recently ", " recentemente ", " a little while ago ",
                             " a while ago ", " ainda agora ", " faz pouco ", " pouco antes "]
        for phrase in recentPhrases where joined.contains(phrase) {
            var rest = joined.replacingOccurrences(of: phrase, with: " ")
            rest = rest.trimmingCharacters(in: .whitespaces)
            words = rest.isEmpty ? [] : rest.split(separator: " ").map(String.init)
            return .around(75, tolerance: 150)
        }
        var index = 0
        while index < words.count {
            var amount: Double?
            var span = 0
            let word = words[index]
            if let glued = word.firstMatch(of: #/^(\d+)(s|seg|min|m|h)$/#), let value = Double(glued.1), let size = unit(String(glued.2)) {
                amount = value * size
                span = 1
            } else if let value = Double(word) ?? numbers[word], index + 1 < words.count, let size = unit(words[index + 1]) {
                amount = value * size
                span = 2
            } else if (word == "meia") && index + 1 < words.count && words[index + 1] == "hora" {
                amount = 1800
                span = 2
            }
            guard let seconds = amount else { index += 1; continue }
            var start = index
            var end = index + span
            var within = false
            if start > 0, ["ha", "faz", "uns", "umas", "cerca", "about", "around"].contains(words[start - 1]) { start -= 1 }
            if start > 0, ["ultimos", "ultimas", "last", "past"].contains(words[start - 1]) { start -= 1; within = true }
            if start > 0, ["nos", "nas", "in", "the"].contains(words[start - 1]) { start -= 1 }
            if start > 0, words[start - 1] == "in", within { start -= 1 }
            if end < words.count, ["atras", "ago", "antes"].contains(words[end]) { end += 1 }
            words.removeSubrange(start..<end)
            if within { return .within(seconds) }
            return .around(seconds, tolerance: max(40, (seconds * 0.35).rounded()))
        }
        return nil
    }

    // MARK: Words

    static let stopwords: Set<String> = [
        // Portuguese
        "a", "o", "as", "os", "um", "uma", "uns", "umas", "de", "do", "da", "dos", "das", "no", "na", "nos", "nas", "em", "ao", "aos",
        "que", "quando", "onde", "como", "com", "sem", "por", "para", "pra", "pro", "e", "ou", "eu", "ele", "ela", "voce", "me", "mim",
        "meu", "minha", "meus", "minhas", "isso", "isto", "esse", "essa", "este", "esta", "aquele", "aquela", "aquilo", "aqui", "la",
        "ali", "vi", "ver", "vendo", "visto", "vimos", "tinha", "tava", "estava", "era", "foi", "ser", "estar", "tem", "ter", "algo",
        "alguma", "algum", "coisa", "tela", "momento", "sobre", "mostrava", "mostrando", "aparecia", "aparece", "qual", "quais",
        "achar", "acha", "encontrar", "procuro", "procurar", "busca", "buscar", "lembra", "lembro", "li", "lendo", "lido", "vez",
        "mais", "muito", "bem", "so", "tipo", "logo", "pouco", "agora", "naquele", "naquela", "nele", "nela", "dele", "dela", "seu", "sua", "lá",
        // English
        "the", "an", "of", "in", "on", "at", "to", "for", "with", "from", "that", "when", "where", "which", "i", "saw", "see",
        "seen", "was", "were", "is", "it", "this", "those", "these", "some", "something", "my", "me", "screen", "moment",
        "showing", "showed", "shown", "about", "there", "find", "had", "have", "read", "looked", "look", "thing", "one", "and", "or"
    ]

    static let colors: [String: ReplaySearchTint] = [
        "vermelho": .red, "vermelha": .red, "vermelhos": .red, "vermelhas": .red, "red": .red,
        "verde": .green, "verdes": .green, "green": .green,
        "amarelo": .yellow, "amarela": .yellow, "laranja": .yellow, "yellow": .yellow, "orange": .yellow,
        "azul": .blue, "azuis": .blue, "blue": .blue
    ]

    private static let colorWords: [ReplaySearchTint: [String]] = [
        .red: ["vermelho", "vermelha", "red"], .green: ["verde", "green"], .yellow: ["amarelo", "yellow"], .blue: ["azul", "blue"]
    ]

    static let priceWords: Set<String> = ["preco", "precos", "price", "prices", "valor", "valores", "custo", "custa", "custava",
                                          "cost", "costs", "quanto", "pricing", "precinho", "dinheiro", "money", "reais"]

    /// Other words for the same idea, in Portuguese and English. Folded.
    static let lexicon: [String: [String]] = {
        var map: [String: [String]] = [:]
        func group(_ words: [String]) { for word in words { map[word, default: []] += words.filter { $0 != word } } }
        group(["erro", "erros", "error", "errors", "falha", "falhas", "falhou", "failed", "failure", "fail", "fails", "exception",
               "fatal", "panic", "traceback", "denied", "negado", "invalid", "invalido", "crash", "crashed", "abort", "aborted",
               "unable", "cannot", "refused", "undefined", "segmentation", "problema", "problem", "rejected", "timeout"])
        group(["aviso", "avisos", "warning", "warnings", "warn", "atencao", "deprecated", "cuidado"])
        group(["preco", "precos", "price", "prices", "valor", "total", "subtotal", "usd", "brl", "frete", "shipping", "checkout",
               "comprar", "buy", "oferta", "desconto", "discount", "parcela", "parcelas", "mensal", "monthly", "plano", "plan"])
        group(["orcamento", "orcamentos", "budget", "budgets", "custo", "custos", "cost", "costs", "despesa", "despesas", "expense",
               "expenses", "gasto", "gastos", "receita", "receitas", "revenue", "previsto", "forecast", "planejado", "financeiro"])
        group(["fatura", "faturas", "invoice", "invoices", "boleto", "recibo", "receipt", "pagamento", "payment", "cobranca", "bill"])
        group(["pedido", "pedidos", "order", "orders", "compra", "compras", "purchase"])
        group(["mensagem", "mensagens", "message", "messages", "msg", "dm"])
        group(["documento", "documentos", "document", "documents", "doc", "docs", "arquivo", "arquivos", "file", "files"])
        group(["build", "builds", "compile", "compiling", "compilacao", "compilar", "compilou"])
        group(["teste", "testes", "test", "tests", "testing", "passed", "passou"])
        group(["deploy", "deployed", "release", "lancamento", "publish", "publicar", "publicado"])
        group(["login", "entrar", "signin", "conta", "account", "acesso"])
        group(["voo", "voos", "flight", "flights", "passagem", "passagens", "embarque", "boarding"])
        group(["reserva", "reservas", "booking", "reservation", "hotel"])
        group(["endereco", "address", "rua", "street", "cep", "zip"])
        group(["telefone", "phone", "celular", "mobile"])
        group(["grafico", "graficos", "chart", "charts", "graph", "dashboard"])
        group(["foto", "fotos", "imagem", "imagens", "image", "images", "photo", "photos", "picture"])
        group(["reuniao", "meeting", "agenda", "calendario", "calendar", "evento", "event"])
        group(["contrato", "contract", "acordo", "agreement", "termos", "terms"])
        group(["tarefa", "tarefas", "task", "tasks", "todo", "issue", "issues", "ticket", "tickets"])
        group(["relatorio", "report", "relatorios", "reports", "resumo", "summary"])
        group(["noticia", "noticias", "news", "artigo", "article"])
        group(["video", "videos", "youtube", "player"])
        group(["codigo", "code", "funcao", "function", "classe", "class"])
        return map
    }()
}
