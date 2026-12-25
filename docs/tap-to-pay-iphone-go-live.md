# Tap to Pay on iPhone: what Apple still has to allow (Vesopa Go)

Written 25 December 2026. The payment provider is Stripe (Vesopa Pay). We know of nothing in the app
that stops Tap to Pay; what is missing is Apple's second permission.

## What Apple has granted

| Permission | State | What it gives |
|---|---|---|
| Development | Granted, November 2026 | Only the test copy on go.vesopa.com/install, only on iPhones registered with Apple by name |
| Publishing (Apple also says "distribution") | **Not granted.** On 26 November our notes say it was never asked for, and nothing since says it was | TestFlight and the App Store |

**Not known:** whether anybody has written to Apple since 26 November; Apple's case ID; whether the
checklist in Apple's email differs from the one we built to (Stripe's guide to Apple's rules).
An iPad can never take Tap to Pay, whatever Apple allows.

## Steps, in order

1. **New test copy.** Ask for "iOS - Vesopa Go" to be run with `adhoc`. The copy on the install page
   (1.3.17) is older than the work of 25 December that Apple will want to see.
2. **Find Apple's email** of November 2026 from ttpoientitlements@apple.com, in the mailbox of the
   Apple developer account's Account Holder. It has the case ID. If a request was already sent, stop
   here and answer that thread instead.
3. **Film the three videos** below.
4. **Reply to that same email** with the text below, the videos and Apple's checklist, filled in.
5. **Wait.** Stripe's guide says one to two weeks, usually with one or two rounds of questions. After
   two weeks without an answer, write to support@stripe.com with the case ID.

## The reply to Apple (fill in the brackets)

> Subject: Re: [subject of Apple's email], case [case ID]
>
> Hello,
>
> We have finished our Tap to Pay on iPhone work with the development entitlement and ask for the
> publishing entitlement, for TestFlight and the App Store.
>
> App: Vesopa Go. Bundle ID: com.vesopa.go. Apple ID: 6827395109. Team ID: [Team ID].
> Region: United Kingdom.
> Payment provider: Stripe (Stripe Terminal SDK). Our first request named Dojo. The app now takes
> Tap to Pay on iPhone through Stripe only.
>
> New venues sign up in the app, and Stripe checks the business there. Only a manager can accept the
> Tap to Pay on iPhone terms. Anyone else is told to contact a manager.
> One point to check with you: Stripe's SDK does not let an app ask whether the terms were accepted,
> so the app remembers that this iPhone was once made ready, and Apple's own terms screen decides.
>
> Attached: 1. New user flow. 2. Existing user flow. 3. Checkout flow. 4. The completed checklist.
> Test account for your review: [sign-in and PIN, or "on request"].
>
> Kind regards,
> [name], [role], [company]

## The videos (filmed with a second phone, on a registered iPhone with the new test copy)

Apple's terms appear only on an iPhone and Apple Account that have not accepted them. Stripe's guide says an
account can be unlinked to film them again. Payments at The Vesopa Kitchen are real: refund them after.

1. **New user.** Open Vesopa Go, Register a new venue, the business and identity steps. Then sign on as a
   manager: the "Tap to Pay on iPhone" introduction opens by itself. Tap Set up, let the
   progress run to the end, accept Apple's terms when they appear, go through Apple's teaching screens. Last, Settings, Cards and payments, "How to
   use Tap to Pay on iPhone".
2. **Existing user.** An iPhone where it is not set up yet. Sign on, show the introduction, tap Not now. Ring
   up an item, Pay: "Tap to Pay on iPhone" is the first key. Then Settings, Set up Tap to Pay on iPhone, terms,
   progress, teaching screens. Also sign on as staff who are not managers: the app asks for a manager.
3. **Checkout.** Ring up two items, Pay, show every way to pay. Tap to Pay on iPhone, a card on the top of the
   iPhone, processing, approved, send the receipt. Then a card that asks for its PIN (usually a larger amount;
   the bank decides). Then a card that cannot finish by tap: ask for another card or a phone wallet, and
   take it with Tap to Pay on iPhone.

## When Apple says yes

1. Check the App ID: developer.apple.com, Identifiers, com.vesopa.go, Additional Capabilities, Tap to Pay on
   iPhone is ticked, for distribution too.
2. Run "iOS - Vesopa Go" as usual. No code changes. The log must say "in the App Store profile, signed in".
   The line "not granted to this App ID yet" can be ignored.
3. Everyone needs that new build. A copy already installed never gains Tap to Pay.
4. Try one payment from TestFlight, then send it to App Review. App Review also needs App Privacy
   published in App Store Connect; on 26 November it was not.
5. On launch day Apple requires a launch email, a full screen in the app (built) and a push notification to
   everyone who can use it, with Apple's own words and pictures. The email and the push are **not made yet**. Blog
   posts and press about it go to Apple for approval first.
