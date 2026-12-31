import { balanced, cabNoReserveBadge, cabCapturePredatesResult, cabLotPhotos, cabOtherLotPhotoKeys, cabPhotoSet, decode, easternToIso, parseCabDepth, parseEnd } from "./cabPage.ts";

const eq = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); };

Deno.test("entities decode in one pass", () => eq(decode("a &amp;lt; b &amp; c &#39;d&#39;"), "a &lt; b & c 'd'"));

Deno.test("balanced keeps nested divs", () => {
  const h = '<div class="a">x<div>y</div>z</div><div>after</div>';
  eq(balanced(h, 0), "x<div>y</div>z");
});

Deno.test("eastern wall time becomes UTC across DST", () => {
  eq(easternToIso("October 13, 2026 @ 10:16 PM"), "2026-10-14T02:16:00.000Z");
  eq(easternToIso("February 11, 2026 @ 2:14 PM"), "2026-02-11T19:14:00.000Z");
});

Deno.test("end phrase reads zone and year", () => {
  eq(parseEnd("Ended February 11th at 2:14 PM EST", "2/11/26", new Date("2026-10-15T00:00:00Z")), "2026-02-11T19:14:00.000Z");
  eq(parseEnd("Ending October 16th at 2:21 PM EDT", null, new Date("2026-10-15T00:45:00Z")), "2026-10-16T18:21:00.000Z");
});

const page = (stats: string) => `<div class="gallery-preview"><img src="https://media.carsandbids.com/cdn-cgi/image/width=542,quality=70/h/photos/a/b.jpg?t=1"></div>` +
  `<div class="auction-bidbar"><div class="bid-bar  ended"><ul class="bid-stats">${stats}</ul></div></div><p class="end-time">Ended February 11th at 2:14 PM EST</p>` +
  `<dd class="seller"><div class="username"><a class="user" href="https://carsandbids.com/user/sam">sam</a></div></dd>` +
  `<div class="detail-section detail-highlights"><h4>Highlights</h4><div class="detail-body"><p>one</p><div><p>two</p></div></div></div>` +
  `<div class="cnb-details-comments"><ul><li data-id="c1" id="comment-c1" class="comment "><div class="username"><a class="user" href="https://carsandbids.com/user/amy">amy</a><span class="time" data-full="x" title="February 11, 2026 @ 1:00 PM"></span></div><div class="content"><div class="message"><p>Nice <b>car</b>?</p></div><div class="interact"><button class="btn btn-upvote"><svg></svg>3</button></div></div></li></ul></div>`;

Deno.test("sold page: outcome, price, description, seller, comment and photo", () => {
  const d = parseCabDepth(page('<li class="ended"><span class="value">Sold for <span class="bid-value">$16,250</span></span></li><li class="time"><span class="value"><span class="time-ended">2/11/26</span></span></li>'), new Date("2026-10-15T00:00:00Z"));
  eq([d.outcome, d.amount, d.endedAt, d.seller?.name], ["sold", 16250, "2026-02-11T19:14:00.000Z", "sam"]);
  eq(d.sections[0].text, "one\ntwo");
  eq([d.comments.length, d.comments[0].author, d.comments[0].text, d.comments[0].likes, d.comments[0].postedAt], [1, "amy", "Nice car?", 3, "2026-02-11T18:00:00.000Z"]);
  eq(d.photos, ["https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=70/h/photos/a/b.jpg"]);
});

Deno.test("ended without Sold for is not a sale", () => {
  const d = parseCabDepth(page('<li class="ended"><span class="value">High Bid <span class="bid-value">$9,000</span></span></li><li>Reserve Not Met</li>'), new Date("2026-10-15T00:00:00Z"));
  eq([d.outcome, d.amount], ["reserve_not_met", 9000]);
});

Deno.test("a retained pre-close live frame cannot replace a known ended result", () => {
  const captured = "2026-07-27T18:02:54.148Z";
  const end = "2026-07-29T18:41:02.745Z";
  const live = parseCabDepth(page('<li><span class="bid-value">$9,000</span></li>').replace('bid-bar  ended', 'bid-bar active'), new Date(captured));
  eq(live.outcome, "active");
  for (const auction_status of ["sold", "ended", "reserve_not_met"]) {
    eq(cabCapturePredatesResult(captured, live.outcome, { auction_status, auction_end_date: end }), true);
  }
  eq(cabCapturePredatesResult(end, live.outcome, { auction_status: "sold", auction_end_date: end }), true);
});

Deno.test("final captures, current live lots and newer contradictory captures keep their existing path", () => {
  const end = "2026-07-29T18:41:02.745Z";
  const prior = { auction_status: "sold", auction_end_date: end };
  const sold = parseCabDepth(page('<li class="ended">Sold for <span class="bid-value">$16,250</span></li>'), new Date("2026-07-30T00:00:00Z"));
  eq(cabCapturePredatesResult("2026-07-30T00:00:00Z", sold.outcome, prior), false);
  eq(cabCapturePredatesResult("2026-07-27T00:00:00Z", "active", { ...prior, auction_status: "active" }), false);
  eq(cabCapturePredatesResult("2026-07-30T00:00:00Z", "active", prior), false);
  eq(cabCapturePredatesResult("2026-07-27T00:00:00Z", "active", {}), false);
});

Deno.test("unknown capture/end clocks do not invent a chronological conflict", () => {
  for (const clock of [null, undefined, "invalid"]) {
    eq(cabCapturePredatesResult(clock, "active", { auction_status: "sold", auction_end_date: "2026-07-29T00:00:00Z" }), false);
    eq(cabCapturePredatesResult("2026-07-27T00:00:00Z", "active", { auction_status: "sold", auction_end_date: clock }), false);
  }
});

// Shaped like the retained 92xXv4Oa capture (2026-07-27): the lot's gallery shares set 3yvlj0Do; the rails below the comments
// are links to other auctions with their own 768, 356x260 and 148x126 renders, some with seller-named files and no set id.
const M = "https://media.carsandbids.com/cdn-cgi/image";
const img = (opts: string, path: string) => `<img src="${M}/${opts}/9004/photos/${path}?t=1">`;
const card = (lot: string, ...imgs: string[]) =>
  `<li class="auction-item"><div class="LazyLoad"><a class="hero" title="Other" href="https://carsandbids.com/auctions/${lot}/other-car"><div class="preload-wrap">${imgs.join("")}</div></a></div></li>`;
const lotPage = (rails: string, bidbarAfterRails = false) =>
  `<div class="row auction-photos"><div class="gallery-preview"><div class="preload-wrap main">${img("width=2080,quality=70", "3yvlj0Do-EpLCSxj/edit/jAdnL.jpg")}</div>` +
  `<div class="images">${img("width=542,quality=70", "3yvlj0Do-MIQ9Hac/edit/wgwPO.jpg")}${img("width=542,quality=70", "exterior/3yvlj0Do--qXdYyQ/edit/6hJFo.jpg")}</div></div>` +
  (bidbarAfterRails ? "" : `<div class="auction-bidbar"></div>`) +
  `<a class="share" href="https://carsandbids.com/auctions/92xXv4Oa/1997-bmw-m3-coupe">${img("width=768,quality=70", "3yvlj0Do-EpLCSxj/edit/jAdnL.jpg")}</a>` +
  `<div class="cnb-details-comments"><img src="${M}/width=80,height=80,quality=70,fit=cover/abc/photos/3yE6VOR3-UVVWTo8ijAT.jpg">` +
  `<img src="${M}/width=180,quality=70/e0b9/attachments/92xXv4Oa-yp5UNAF.jpeg"></div>` +
  `<div class="sidebar"><h5>Ending soon</h5><ul class="side-auctions-list">${rails}</ul></div>` +
  (bidbarAfterRails ? `<div class="auction-bidbar"></div>` : "");
const rails =
  card("9eeZzWwg", img("width=768,quality=70", "30xvA242-TnXslZ7/edit/oaDat.jpg")) +
  card("9lZk64MG", img("width=768,quality=70", "SubaruBaja2006008/edit/te_Gl.jpg")) +
  card("r4D1dzGL", img("width=356,height=260,quality=70", "exterior/KmmMMmlY-vPv9eC8/edit/yPjdT.jpg"),
    img("width=148,height=126,quality=70", "interior/KmmMMmlY-u-GbNEF/edit/s7ovF.jpg")) +
  card("3Blv7vAE", img("width=356,height=260,quality=70", "application/s-na2z0u9/edit/d3_Rb.jpg"));
const keyOf = (u: string) => u.replace(/^.*\/photos\//, "").split("?")[0];

Deno.test("photo set id is the listing's gallery prefix; seller-named files have none", () => {
  eq(cabPhotoSet(`${M}/width=542,quality=70/h/photos/exterior/3yvlj0Do--qXdYyQ/edit/6hJFo.jpg`), "3yvlj0Do");
  eq(cabPhotoSet(`${M}/width=768,quality=70/h/photos/30xvA242-TnXslZ7/edit/oaDat.jpg`), "30xvA242");
  eq([cabPhotoSet(`${M}/width=768/h/photos/SubaruBaja2006008/edit/x.jpg`), cabPhotoSet(`${M}/width=768/h/photos/application/s-na2z0u9/edit/x.jpg`)], [null, null]);
});

Deno.test("cards linking to other auctions are other lots; a link to this lot is not", () => {
  const html = lotPage(rails);
  eq([...cabOtherLotPhotoKeys(html, "92xXv4Oa")].map((k) => k.replace(/^.*\/photos\//, "")).sort(),
    ["30xvA242-TnXslZ7/edit/oaDat.jpg", "SubaruBaja2006008/edit/te_Gl.jpg", "application/s-na2z0u9/edit/d3_Rb.jpg",
      "exterior/KmmMMmlY-vPv9eC8/edit/yPjdT.jpg", "interior/KmmMMmlY-u-GbNEF/edit/s7ovF.jpg"]);
});

Deno.test("page photos are the lot's own: gallery and its set, never the other lots' cards", () => {
  const got = cabLotPhotos(lotPage(rails), "92xXv4Oa").map(keyOf);
  eq(got, ["3yvlj0Do-EpLCSxj/edit/jAdnL.jpg", "3yvlj0Do-MIQ9Hac/edit/wgwPO.jpg", "exterior/3yvlj0Do--qXdYyQ/edit/6hJFo.jpg"]);
});

Deno.test("without a gallery no page photo is taken as the lot's", () => {
  eq(cabLotPhotos(lotPage(rails).replace("gallery-preview", "gallery-gone"), "92xXv4Oa"), []);
});

Deno.test("gallery reader drops cards even when the bid bar comes after the rails", () => {
  for (const late of [false, true]) {
    const d = parseCabDepth(lotPage(rails, late), new Date("2026-10-15T00:00:00Z"), "92xXv4Oa");
    eq(d.photos.map(keyOf), ["3yvlj0Do-EpLCSxj/edit/jAdnL.jpg", "3yvlj0Do-MIQ9Hac/edit/wgwPO.jpg", "exterior/3yvlj0Do--qXdYyQ/edit/6hJFo.jpg"]);
    eq(d.photos.every((u) => u.includes("/cdn-cgi/image/width=2080,quality=70/")), true);
  }
});

Deno.test("Sold After is a separate agreement with no known sale date, not the auction high bid", () => {
  const d = parseCabDepth(page('<li class="ended">Sold After for <span class="bid-value">$16,000</span></li>')
    .replace("February 11th at 2:14 PM EST", "December 8th at 7:38 PM UTC"), new Date("2026-12-13T00:00:00Z"));
  eq([d.outcome, d.amount, d.endedAt, d.postAuctionSale],
    ["ended", null, "2026-12-08T19:38:00.000Z", { kind: "post_auction_sale", price: 16000, occurred_at: null }]);
});

Deno.test("older native comment markup and a bid without an explicit sale", () => {
  const d = parseCabDepth(page('<li class="ended">Bid to <span class="bid-value">$5,100</span></li>')
    .replace(' id="comment-c1"', ''), new Date("2026-12-13T00:00:00Z"));
  eq([d.comments[0].id, d.outcome, d.amount, d.postAuctionSale], ["c1", "ended", 5100, null]);
});

Deno.test("expanded album uses ordered seller filenames only with a complete matching preview and count", () => {
  const img = (file: string) => `<img src="${M}/width=100/9004/photos/${file}.jpg?t=1">`;
  const anchor = (file: string) => `<div class="gallery-preview">${img(file)}</div>`;
  const make = (...files: string[]) => `<div class="gallery-thumbs ">${files.map((f, i) =>
    `<button aria-label="View image ${i+1}" class="thumb"><div>${img(f)}</div></button>`).join("")}</div>`;
  const preview = anchor("Corvette8") + "All Photos (3)";
  const full = make("Corvette1", "Corvette6", "Corvette8");
  const read = (h: string) => parseCabDepth(h, new Date("2026-12-13"), "37D7O1q0").photos.map(keyOf);
  eq(read(preview + full + img("outside")), ["Corvette1.jpg","Corvette6.jpg","Corvette8.jpg"]);
  eq(read(full), []);
  for (const bad of [make("A","B","C"), make("A","Corvette8","A"), make("A","Corvette8"),
    full.replace("image 2","image 4"), full + full, full + card("FOREIGN1",img("Corvette6"))]) {
    eq(read(preview + bad), ["Corvette8.jpg"]);
  }
});

Deno.test("a single cross-listed photo stays out without discarding the other numbered frames", () => {
  const img = (n: number) => `<img src="${M}/width=100/set/photos/Frame${n}.jpg">`;
  const order = Array.from({ length: 12 }, (_, i) => i + 1);
  const album = '<div class="gallery-thumbs ">' + order.map(n =>
    `<button aria-label="View image ${n}">${img(n)}</button>`).join("") + "</div>";
  const preview = order.slice(0, 9);
  const read = (frames: number[], others: number[], strip = album) => {
    const page = '<div class="gallery-preview">' + frames.map(img).join("") + "</div>All Photos (12)" +
      strip + card("FOREIGN1", others.map(img).join(""));
    return parseCabDepth(page, new Date("2026-12-13"), "30RQpBAV").photos.map(keyOf);
  };
  const names = (nums: number[]) => nums.map(n => `Frame${n}.jpg`);
  eq(read(preview, [10]), names(order.filter(n => n !== 10)));
  eq(read(preview, [1]), names(order.slice(1)));
  eq(read(preview, [10,11]), names(preview));
  eq(read(preview.slice(1), [11]), names(preview.slice(1)));
  eq(read([...preview.slice(1), 13], [13, 11]), names(preview.slice(1)));
  eq(read(preview, [10], album.replace("image 11", "image 12")), names(preview));
});

Deno.test("adjacent hidden label, closing bid and later agreement keep distinct amounts", () => {
  const end = (txt: string) => page(`<li class="ended"><span class="tag d-none">Auction Ended</span><span class="value">${txt} <span class="bid-value">$8,100</span></span></li>`);
  const notice = '<li data-id="rNvY5AxP" class="system-comment"><div class="content"><div class="message"><p>Reserve not met, bid to $8,000</p></div></div></li>';
  const read = (h: string) => {
    const d = parseCabDepth(h, new Date("2026-12-13"), "r4BgkBox");
    return [d.outcome, d.amount, d.postAuctionSale?.price ?? null];
  };
  eq(read(end("Sold After for")+notice), ["reserve_not_met",8000,8100]);
  eq(read(end("Sold After for")+notice.replace("system-comment","comment")), ["ended",null,8100]);
  eq(read(end("Bid to")+notice), ["ended",8100,null]);
  eq(read(end("Bid to")+notice.replace("8,000","8,100")), ["reserve_not_met",8100,null]);
  eq(read(end("Sold for")+notice), ["sold",8100,null]);
});

Deno.test("the closed lot's own matching stats prove a reserve miss when discussion is truncated", () => {
  const title = '<h1>Example</h1><h2>Coupe</h2>';
  const bar = '<div class="bid-bar  ended"><div class="bar-bg "><ul class="bid-stats"><li class="ended">' +
    '<span class="tag d-none">Auction Ended</span><span class="value">Bid to <span class="bid-value">$15,100</span></span></li></ul></div></div>';
  const panel = '<div id="auction-jump"></div><div class="cnb-details-stats  ended"><h3>Closed Auction Stats</h3>' +
    '<div class="stats-wrap"><h4 class="details-subheading">Example · <span title="Reserve auctions">Reserve</span></h4>' +
    '<div class="stats-meta"><div class="current-bid ended d-flex flex-column flex-shrink-1 ">' +
    '<div class="d-flex bidder "><h4>Reserve not met, bid to</h4></div>' +
    '<span class="bid-value"><span class="dollar">$</span>15,100</span></div><ul class="stats"></ul></div></div></div>';
  const comments = '<div class="cnb-details-comments comments">';
  const read = (html: string) => {
    const d = parseCabDepth(html, new Date("2026-12-22"), "KPy1pEvV");
    return [d.outcome, d.amount, d.postAuctionSale?.price ?? null];
  };
  const full = title + bar + panel + comments;
  eq(read(full), ["reserve_not_met",15100,null]);
  eq(read(full.replace('class="bid-bar  ended"', 'class="bid-bar mini ended"')), ["unknown",null,null]);
  for (const html of [
    title + bar + comments, title + bar + comments + panel, title + bar + panel + panel + comments,
    title + bar + panel.replace("15,100","15,101") + comments,
    title + bar + panel.replace('<div class="stats-meta">', '<div class="stats-meta">Other</div><div class="stats-meta">') + comments,
    full.replace("current-bid ended", "current-bid endedElsewhere"),
    full.replace("Closed Auction Stats","Another Auction"), full.replace("current-bid ended","current-bid"),
    full.replace("Reserve not met, bid to","Current Bid"), full.replace(">Reserve<",">No Reserve<"),
    full.replace("<h2>",'<h2><span class="cnb-nr-tag">No Reserve</span>'),
    full + '<li data-id="9999" class="system-comment"><div class="content"><div class="message"><p>Reserve not met, bid to $9,900</p></div></div></li>',
  ]) eq(read(html), ["ended",15100,null]);
  eq(read(full.replace("Bid to","Sold After for")), ["ended",null,15100]);
  eq(read(full.replace("Bid to","Sold for")), ["sold",15100,null]);
});

Deno.test("no reserve comes only from this car's heading badge", () => {
  const tag = '<span title="No reserve auctions" class="cnb-nr-tag ">No Reserve</span>';
  const title = "<h1>Audi S5</h1>";
  eq(cabNoReserveBadge(title + "<div><h2>" + tag + "Manual</h2></div>"), true);
  eq(cabNoReserveBadge(title + "<h2>Manual</h2><p>Was there no reserve</p><h2>" + tag + "</h2>"), false);
  eq(cabNoReserveBadge(title + '<div class="gallery-preview"><h2>' + tag + "</h2>"), false);
  eq(cabNoReserveBadge(title + "<h2>No reserve</h2>"), false);
  eq(cabNoReserveBadge("<h2>" + tag + "</h2>"), false);
});

Deno.test("cancelled lots don't inherit the sale or bid on the next recommendation", () => {
  const title = '<div class="bid-bar  ended"><div class="bar-bg "><ul class="bid-stats">' +
    '<li class="ended"><span class="tag d-none">Auction Ended</span><span class="value">Auction Canceled</span></li>' +
    '<li class="time"><span class="value"><span class="time-ended">11/6/26</span></span></li></ul></div></div>';
  const panel = '<div id="auction-jump"></div><div class="cnb-details-stats  ended"><h3>Closed Auction Stats</h3>' +
    '<div class="stats-wrap"><h4 class="details-subheading">Coupe · <span title="Reserve auctions">Reserve</span></h4>' +
    '<div class="stats-meta"><div class="current-bid ended d-flex flex-column flex-shrink-1 cancelled">' +
    '<div class="bid-value">Canceled</div></div><ul class="stats"></ul></div></div></div>';
  const related = '<div class="bid-bar mini ended sold "><div class="bar-bg"><ul class="bid-stats">' +
    '<li class="ended"><span class="value">Sold for <span class="bid-value">$30,000</span></span></li></ul></div></div>';
  const comments = '<div class="cnb-details-comments comments">';
  const read = (html: string) => {
    const d = parseCabDepth(html, new Date("2026-12-22"), "3xYp1AxQ");
    return [d.outcome, d.amount, d.endedAt, d.buyer, d.currentBidder, d.postAuctionSale];
  };
  const full = title + related + panel + comments;
  for (const html of [full, full.replace("Sold for", "Bid"), title + panel + comments]) {
    eq(read(html), ["cancelled", null, null, null, null, null]);
  }
  for (const html of [
    related, related + panel + comments, title + related + comments, title + related + comments + panel,
    full.replace("Closed Auction Stats", "Other"), full.replace(">Canceled<", ">Bid<"),
    full.replace('class="bid-bar  ended"', 'class="bid-bar mini ended"'), full.replace(panel, panel + panel),
    full.replace("Auction Canceled", 'Sold for <span class="bid-value">$21,000</span>'),
    comments + title + panel, full.replace("</ul>", ""),
  ]) eq(read(html), ["unknown", null, null, null, null, null]);
});

Deno.test("live and empty subject bars ignore an ended recommendation", () => {
  const mini = '<div class="bid-bar mini ended"><ul class="bid-stats"><li class="ended">Sold for ' +
    '<span class="bid-value">$33,000</span></li></ul></div>';
  for (const amount of [null, 2450]) {
    const lot = '<div class="bid-bar active"><ul class="bid-stats">' +
      (amount ? '<li><span class="bid-value">$2,450</span></li>' : '<li>No bids</li>') + '</ul></div>';
    const d = parseCabDepth(lot + mini, new Date("2026-12-22"), "3xYp1AxQ");
    eq([d.outcome, d.amount], ["active", amount]);
  }
});

Deno.test("a removed account cannot borrow the next user's identity or another row's bid", () => {
  const bid = '<li data-id="row" id="comment-row" class="bid "><div class="username">' +
    '<span class="user">[removed]</span><span class="time" title="February 11, 2020 @ 1:55 PM"></span></div>' +
    '<div class="content"><dl class="placed-bid "><dd class="bid-value">$5,765</dd></dl></div></li>';
  const following = '<li data-id="hidden" class="flagged-comment"><a class="user" href="/user/next">next</a></li>';
  const read = (s: string) => parseCabDepth(s + following, new Date("2020-02-13")).comments;
  const [b] = read(bid);
  eq([b.author, b.profileUrl, b.id, b.bidAmount, b.postedAt], ["Unknown", null, "row", 5765, "2020-02-11T18:55:00.000Z"]);
  for (const bad of [bid.replace("comment-row", "comment-else"), bid.replace("[removed]", "anonymous"),
    bid.replace("1:55 PM", ""), bid.replace("username", "content"), bid.replace('class="bid "', 'class="comment "')]) {
    eq(read(bad), []);
  }
  const msg = bid.replace('class="bid "', 'class="comment "').replace(/<dl.*<\/dl>/, '<div class="message">Readable</div>');
  eq(read(msg).map(x => [x.text, x.author, x.bidAmount]), [["Readable", "Unknown", null]]);
});

Deno.test("photo-only replies bind the actual attachments to one native row and lot", () => {
  const link = M + "/width=180,quality=70/123abc/attachments/AbCd1234-item.jpeg?t=1";
  const media = '<div class="attachments"><button aria-label="View image 1"><div><img src="' + link + '"></div></button></div>';
  const header = '<li data-id="r1" class="comment "><a class="user" href="/user/seller">seller</a>' +
    '<span class="time" title="February 11, 2020 @ 1:55 PM"></span><div class="message"><ul><li></li></ul></div>';
  const read = (s: string) => parseCabDepth(header + s + '</li>', new Date("2020-02-13"), "AbCd1234").comments;
  eq(read(media).map(c => [c.id, c.author, c.text, c.mediaUrls]), [["r1", "seller", "", [link]]]);
  for (const bad of [media.replace("AbCd1234", "abcd1234"), media.replace("attachments/", "photos/"),
    media.replace("View image 1", "View image 3"), media.replace(".com/", ".com.example/"), "</li>" + media]) {
    eq(read(bad), []);
  }
});
