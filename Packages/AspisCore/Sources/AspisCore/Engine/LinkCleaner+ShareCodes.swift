// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

extension LinkCleaner {
    /// Codes that large websites and their apps put into a link when someone shares it: they say who passed it on, or how someone got to
    /// the page. Only for links to pass on, because a website may need some of them for the page that is open.
    /// `amazon.*` stands for all endings of a name. Nothing goes in here that chooses what a page shows, such as YouTube's `t` (the time).
    static let shareCodes: [(websites: [String], codes: Set<String>)] = [
        (["youtube.com", "youtu.be"], ["si", "pp", "feature"]),
        (["instagram.com", "threads.com", "threads.net"], ["igsh", "igshid", "xmt"]),
        (["facebook.com"], ["mibextid", "rdid", "share_url", "__tn__", "__cft__[0]"]),
        (["tiktok.com"], ["_r", "_t", "is_from_webapp", "sender_device", "sender_web_id", "share_app_id", "share_link_id"]),
        (["x.com", "twitter.com"], ["s", "t"]),
        (["spotify.com"], ["si", "nd", "dlsi"]),
        (["reddit.com"], ["share_id", "rdt"]),
        (["linkedin.com"], ["trk", "trackingId", "lipi", "rcm"]),
        (["amazon.*"], ["ref", "ref_", "qid", "sr", "sprefix", "crid", "dib", "dib_tag", "content-id", "pd_rd_i", "pd_rd_r", "pd_rd_w", "pd_rd_wg",
                        "pf_rd_i", "pf_rd_m", "pf_rd_p", "pf_rd_r", "pf_rd_s", "pf_rd_t", "social_share"]),
        (["ebay.*"], ["_trkparms", "_trksid", "mkcid", "mkevt", "mkrid", "ssspo", "sssrc", "ssuid", "amdata"]),
        (["aliexpress.com"], ["spm", "scm", "algo_pvid", "algo_exp_id", "pdp_npi", "curPageLogUid", "utparam-url"]),
        (["google.*"], ["ved", "ei", "sca_esv", "sxsrf", "gs_lp", "gs_lcrp", "sclient", "iflsig", "uact", "oq", "aqs", "sourceid"]),
        (["bing.com"], ["cvid", "form", "qs", "sp", "sc", "sk", "ghc", "lq", "pq"])
    ]

    static func shareCodes(on host: String) -> Set<String> {
        let names = Set(EntityDomain.keys(ofHost: host))
        return shareCodes.filter { entry in
            entry.websites.contains { names.contains($0) || DomainNormalizer.domain(host, matchesScope: $0) }
        }.reduce(into: []) { $0.formUnion($1.codes) }
    }
}
