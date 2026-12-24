// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// The words the built-in patterns know, in the languages of the app: English, Italian, French, German, Spanish, Brazilian
/// Portuguese and Japanese, one line each. `HelperLanguageTests` checks that every example the app offers is understood.
struct HelperVocabulary: Sendable {
    /// Count only as whole words, because they are also part of others: "pay" is in "paywall".
    var words: Set<String> = []
    /// Count anywhere: stems, and Japanese, which has no spaces.
    var parts: [String] = []

    /// - Parameter text: In lower case.
    func isIn(_ text: String) -> Bool {
        parts.contains(where: text.contains)
            || !words.isDisjoint(with: text.split { !($0.isLetter || $0.isNumber) }.map(String.init))
    }
}

// MARK: - Requests for a rule

extension HelperVocabulary {
    static let scroll = HelperVocabulary(parts: [
        "scroll",
        "scorrere", "scorrimento",
        "défil",
        "desplaz",
        "rolar", "rolagem",
        "スクロール",
    ])
    static let locked = HelperVocabulary(
        words: ["bloccato", "bloccata", "bloqué", "bloquée", "gesperrt", "blockiert", "bloqueada", "bloqueado", "travada"]
    )
    static let page = HelperVocabulary(parts: ["pagina", "schermo", "page", "seite", "página", "pantalla", "tela"])
    static let allow = HelperVocabulary(
        words: [
            "allow", "whitelist", "exception",
            "consenti", "permetti", "eccezione", "escludi",
            "autorise", "autoriser", "autorisez", "permettre",
            "erlaube", "erlauben", "zulassen", "ausnahme",
            "permite", "permitir", "excepción",
            "permita", "exceção",
        ],
        parts: [
            "stop blocking", "don't block", "do not block",
            "smetti di bloccare", "non bloccare",
            "ne bloque pas", "ne pas bloquer", "arrête de bloquer",
            "nicht blockieren", "nicht mehr blockieren",
            "no bloquear", "no bloquees", "deja de bloquear",
            "não bloquear", "não bloqueie", "pare de bloquear",
            "許可", "例外", "ブロックしない", "ブロックを解除",
        ]
    )
    /// Also said of a page that does not scroll.
    static let unblock = HelperVocabulary(words: [
        "unblock", "sblocca", "riattiva", "débloque", "débloquer", "entsperre", "entsperren", "desbloquea", "desbloquear",
        "desbloqueie",
    ])
    static let block = HelperVocabulary(
        words: [
            "block",
            "blocca", "bloccare", "impedisci",
            "bloque", "bloquer", "bloquez",
            "blockiere", "blockieren", "sperre", "sperren",
            "bloquea", "bloquear",
            "bloqueie", "bloqueia",
        ],
        parts: ["ブロック", "遮断"]
    )
    static let cookies = HelperVocabulary(parts: [
        "cookie", "consent", "gdpr", "privacy banner",
        "consenso", "informativa",
        "einwilligung", "zustimmung",
        "クッキー", "同意",
    ])
    static let newsletter = HelperVocabulary(parts: [
        "newsletter", "subscribe", "signup", "sign-up",
        "iscrizione", "iscriviti", "abbonati", "registrazione",
        "infolettre", "abonnez", "abonner",
        "abonnier",
        "suscri", "suscrí", "boletín",
        "inscreva", "boletim",
        "ニュースレター", "メルマガ", "購読",
    ])
    static let overlay = HelperVocabulary(parts: [
        "sticky", "floating", "fixed bar", "overlay", "popup", "pop-up", "modal", "banner", "paywall",
        "finestra", "muro", "barra fissa", "fisso",
        "fenêtre", "bannière", "bandeau",
        "fenster", "einblendung",
        "ventana", "emergente",
        "janela", "flutuante",
        "ポップアップ", "バナー", "ウィンドウ",
    ])
    static let thirdParty = HelperVocabulary(
        words: ["3p", "tiers", "tierce"],
        parts: ["third-party", "third party", "terze parti", "drittanbieter", "terceros", "terceiros", "サードパーティ", "第三者"]
    )
    static let script = HelperVocabulary(
        words: ["script", "scripts", "js", "javascript", "skript", "skripte"], parts: ["スクリプト"]
    )
    static let image = HelperVocabulary(
        words: [
            "image", "images", "img", "immagini", "immagine", "bild", "bilder", "imagen", "imágenes", "imagem", "imagens",
        ],
        parts: ["画像"]
    )
    static let tracker = HelperVocabulary(parts: [
        "tracker", "tracking", "analytics", "telemetry", "pixel",
        "tracciamento", "tracciatori",
        "traceur", "pistage",
        "rastrea",
        "トラッカー", "トラッキング", "追跡",
    ])

    /// Words for ads among the articles, with what websites in that language write on them.
    static let sponsored: [(asked: HelperVocabulary, label: String)] = [
        (.init(parts: ["sponsorizzat", "promoss", "annunc", "pubblicit", "consigliati"]), "Sponsorizzato"),
        (.init(parts: ["sponsoris", "annonce", "publicit"]), "Sponsorisé"),
        (.init(words: ["anzeige"], parts: ["gesponsert", "werbung", "werbeanzeige"]), "Gesponsert"),
        (.init(parts: ["patrocinad", "publicid", "anuncio", "anúncio", "promocionad"]), "Patrocinado"),
        (.init(parts: ["スポンサー", "広告"]), "スポンサー"),
        (.init(parts: ["sponsored", "promoted"]), "Sponsored"),
    ]
}

// MARK: - Reports of a broken website

extension HelperVocabulary {
    static let payment = HelperVocabulary(
        words: [
            "checkout", "pay", "payment", "payments", "stripe", "paypal", "cart",
            "pagamento", "carrello", "carta",
            "paiement", "payer", "panier", "commande",
            "bezahlen", "zahlung", "bezahlung", "kasse", "warenkorb",
            "pago", "pagos", "pagar", "carrito", "compra",
            "carrinho",
        ],
        parts: ["支払", "決済", "カート", "購入"]
    )
    static let signIn = HelperVocabulary(
        words: [
            "login", "cloudflare", "verify", "oauth",
            "accesso", "accedi", "autenticazione",
            "connexion", "connecter",
            "anmeldung", "anmelden", "einloggen", "passwort",
            "sesión", "acceso", "contraseña",
            "senha", "acesso",
        ],
        parts: ["captcha", "sign in", "log in", "non accede", "ログイン", "サインイン", "認証"]
    )
    static let media = HelperVocabulary(
        words: [
            "video", "videos", "player", "stream", "streaming", "audio", "autoplay",
            "riproduzione",
            "vidéo", "vidéos", "lecteur",
            "videoplayer", "wiedergabe",
            "vídeo", "vídeos", "reproductor",
            "reprodução",
        ],
        parts: ["won't play", "non parte", "動画", "ビデオ", "再生"]
    )
    static let lockedPage = HelperVocabulary(
        words: [
            "scroll", "scrolling", "blank", "frozen", "click", "modal", "paywall",
            "bloccato", "bloccata", "scorrere", "scorre", "scorrimento",
            "défiler", "défile", "défilement", "bloquée", "figée",
            "scrollen", "gesperrt", "eingefroren",
            "desplazar", "desplaza", "desplazamiento", "bloqueada", "congelada",
            "rolar", "rola", "rolagem", "travada",
        ],
        parts: ["スクロール", "固ま"]
    )
}

// MARK: - Texts on a page

extension HelperVocabulary {
    static let adBlockerNotice = HelperVocabulary(parts: [
        "disable your ad blocker", "turn off your ad blocker", "adblock detected", "we noticed you're using an ad",
        "whitelist this site", "please disable adblock",
        "disattiva adblock", "disattiva il tuo adblocker",
        "désactivez votre bloqueur", "désactiver votre bloqueur",
        "werbeblocker", "adblocker deaktivieren",
        "desactiva tu bloqueador", "desactive su bloqueador",
        "desative seu bloqueador", "desative o bloqueador",
        "広告ブロック",
    ])
    static let cookieQuestion = HelperVocabulary(parts: [
        "accept all cookies", "manage preferences",
        "accetta tutti i cookie", "informativa sui cookie",
        "accepter tous les cookies", "tout accepter",
        "alle cookies akzeptieren", "alle akzeptieren",
        "aceptar todas las cookies",
        "aceitar todos os cookies",
        "すべてのcookie", "cookieを",
    ])
    static let subscribeQuestion = HelperVocabulary(parts: [
        "subscribe to our newsletter", "sign up for our newsletter", "get 10% off",
        "iscriviti alla newsletter",
        "abonnez-vous à notre newsletter", "inscrivez-vous à notre newsletter",
        "newsletter abonnieren", "newsletter anmelden",
        "suscríbete a nuestr",
        "assine nossa newsletter", "inscreva-se na nossa newsletter",
        "メルマガに登録", "ニュースレターに登録",
    ])
    /// What a card with an ad says, in the spelling that the rule looks for.
    static let adLabels: [(found: HelperVocabulary, label: String)] = [
        (.init(words: ["sponsored"]), "Sponsored"),
        (.init(words: ["promoted"]), "Promoted"),
        (.init(words: ["advertisement"]), "Advertisement"),
        (.init(words: ["sponsorizzato"]), "Sponsorizzato"),
        (.init(words: ["sponsorisé"]), "Sponsorisé"),
        (.init(words: ["gesponsert"]), "Gesponsert"),
        (.init(words: ["anzeige"]), "Anzeige"),
        (.init(words: ["patrocinado"]), "Patrocinado"),
        (.init(parts: ["スポンサー"]), "スポンサー"),
    ]
}
