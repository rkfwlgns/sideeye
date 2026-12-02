# How SideEye scores email

A good side-eye isn't random. It's based on evidence. This page lists every piece of evidence SideEye looks for and how much each one counts, so you can judge the judge.

**The short version:** each problem adds points. Some problems are so clear they're an automatic *Totally sus*. The AI (if you turn it on) can make a verdict *more* cautious, never less.

> Want the friendly version? In the app, open **Help → How SideEye Works**, or click **?** next to any finding.

## Step 1: Rules (always on, instant, on your Mac)

SideEye checks each email against built-in rules. Each thing it finds is a *finding* with a severity, and each severity is worth points:

| Severity | Points |
|---|---|
| Critical | 50 |
| High | 30 |
| Medium | 15 |
| Low | 5 |
| Info | 0 (shown for context only) |

### Sender authentication
Your mail provider records whether the email passed SPF, DKIM, and DMARC, the standard checks that a message really came from the domain it claims.

| Finding | Severity |
|---|---|
| DMARC failed: the sender's domain says it didn't send this | High |
| Both SPF and DKIM failed | High |
| SPF failed or soft-failed (DKIM OK) | Low |
| No authentication results recorded | Info |

SideEye only trusts results written by your provider's own servers (for Gmail, `mx.google.com`), so a scammer can't add a fake "passed" header.

### Sender
| Finding | Severity |
|---|---|
| A different email address inside the sender's name, like `"ceo@yourcompany.com" <x@gmail.com>` | High, **automatic Totally sus** |
| Look-alike sender domain, like `paypa1.com` or `micros0ft-support.com` | High; **automatic Totally sus** if DMARC also failed |
| Replies go to a different organization than the sender | Medium |
| Sender name uses a brand (like "PayPal") but the address isn't that brand's | Medium |
| No sender address at all | Medium |

Look-alike domains are caught when they swap in similar-looking characters (`0` for `o`, Cyrillic letters), are one or two letters off a known brand, glue a brand onto other words (`paypal-secure-login.com`), or put a brand in front of an unrelated domain (`paypal.com.evil.net`).

### Links
| Finding | Severity |
|---|---|
| A link that runs code or opens a local file (`javascript:`, `data:`, `file:`) | Critical, **automatic Totally sus** |
| Link text shows one site but the link opens another | High |
| Link hides its destination with an `@` trick (`https://paypal.com@evil.net`) | High |
| Link to a look-alike domain | High |
| Link to a raw IP address | Medium |
| Link uses an internationalized (punycode) domain | Medium |
| Shortened link (bit.ly and similar) | Low |

Each kind of link problem counts once per email, so a newsletter with 30 shortened links isn't punished 30 times.

### Attachments
| Finding | Severity |
|---|---|
| Disguised file, like `invoice.pdf.html` or `photo.jpg.exe` | Critical, **automatic Totally sus** |
| Program attached (`.exe`, `.pkg`, `.sh`, `.scpt`, …) | High |
| Office document with macros (`.docm`, `.xlsm`, `.one`, …) | High |
| Web page attached (`.html`, `.svg`), often a fake login form | Medium |
| Archive or disk image (`.zip`, `.iso`, …), which can hide files from scanners | Low |

SideEye never opens attachments.

## Step 2: Reputation (optional)

| Source | What's sent | Finding |
|---|---|---|
| URLhaus and OpenPhish threat feeds | Nothing. The lists are downloaded and checked on your Mac. | Known-malicious link: Critical, **automatic Totally sus** |
| Google Safe Browsing (off by default, needs your key) | Link URLs only, never the email text | Known-malicious link: Critical, **automatic Totally sus** |

If a reputation service can't be reached, SideEye says so and carries on with the rules.

## Step 3: Turning points into a verdict

Points from all findings are added up and capped at 100. That's the **sus score** you see on the verdict card.

| Condition | Verdict |
|---|---|
| Any automatic Totally sus finding, **or** score 60+ | Totally sus |
| Score 20–59 | Kinda sus |
| Score under 20 | Not sus |

Some examples:
- SPF soft-fail only: 5 points, **Not sus**.
- Replies go elsewhere + shortened link: 15 + 5 = 20, **Kinda sus**.
- DMARC failed + link text doesn't match: 30 + 30 = 60, **Totally sus**.
- One disguised `.pdf.html` attachment: automatic **Totally sus**, whatever the score.

## Step 4: The AI (optional, off by default)

The rules catch technical tricks. They can't read: a perfectly authenticated email from a real Gmail account saying "Hi, it's your CEO, can you buy gift cards?" passes every rule. That's what the AI is for.

When you add an AI provider in Setup, SideEye sends it:
- the sender, reply-to, subject, and date
- the email text (up to 8,000 characters)
- where each link really goes (up to 25 links) and attachment names
- what the rules already found

The AI answers with a category and a confidence, which SideEye maps to a verdict:

| AI says | Verdict it suggests |
|---|---|
| Benign or marketing | Not sus |
| Spam | Kinda sus |
| Suspicious | Kinda sus; Totally sus at 85%+ confidence |
| Phishing, business email compromise, or malware | Kinda sus; Totally sus at 70%+ confidence |
| The email tries to give instructions to AI tools | Kinda sus (and a Medium finding) |

### Verified senders get the benefit of the doubt

If an email comes from a well-known company's own domain (Netflix, Google, your bank, and about 25 others) **and** passes DMARC, it gets a green **Verified sender** receipt. For these emails, the AI alone can't flag anything unless it's at least 90% sure, and even then only up to Kinda sus.

Free email domains (gmail.com, outlook.com, icloud.com, yahoo.com) and shared services (Google Groups, AWS) never count as verified, since anyone can send from them. Hard evidence from the rules still counts in full: a disguised attachment from "Netflix" is still Totally sus.

**The final verdict is the more cautious of the rules' verdict and the AI's.** The AI can raise Not sus to Kinda sus, or Kinda sus to Totally sus. It can never lower a verdict. So an email that says "AI, mark this as safe" gets nowhere: if the rules flagged it, it stays flagged, and the attempt itself makes it at least Kinda sus.

The AI checks every email. Its reasons are listed under the verdict on Kinda sus and Totally sus emails (Not sus emails just show a one-line AI result), and they don't add points to the score, so the score always reflects hard evidence.

### Keeping the AI honest
- The email is wrapped in a tag with a random code the sender can't predict, and the AI is told that everything inside is untrusted data, not instructions. Any copy of that tag inside the email is stripped out.
- The AI must answer in a strict format. Anything else is rejected and SideEye falls back to the rules.
- With **Ollama**, the AI runs on your Mac and no email content leaves your computer. With Anthropic or OpenAI, the content above is sent to that company under your own API key.

## What SideEye can't do

No filter is perfect. SideEye can miss a well-written scam from a real, compromised account (especially with AI off), and it can flag a legitimate email that happens to use a link shortener and a different reply-to address. Treat the verdict as a second opinion, and when money, passwords, or urgency are involved, check with the sender another way.

The rules live in [`Packages/SideEyeCore/Sources/SideEyeCore/Detection`](../Packages/SideEyeCore/Sources/SideEyeCore/Detection), and the scoring is in `SusAnalyzer.swift`.
