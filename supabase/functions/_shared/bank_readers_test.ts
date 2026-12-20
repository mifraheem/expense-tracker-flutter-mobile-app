// deno test supabase/functions/_shared/bank_readers_test.ts
// Samples are real alert layouts with the names and numbers changed.
import { assertEquals } from "jsr:@std/assert@1";
import { readBankEmail } from "./bank_readers.ts";

const read = (from: string, subject: string, body: string) =>
  readBankEmail(from, subject, body) as any;

Deno.test("NayaPay money in from own Meezan account is a transfer", () => {
  const r = read("service@nayapay.com", "You got Rs. 300 from Ali Khan 🎉", `
NayaPay
Cha-Ching!
Ali Khan
Meezan-0765
17 Dec 2026, 11:04 PM
Rs. 300
AMOUNT DETAILS
Amount Received
Rs. 300
Service Fee (Incl. Tax)
Rs. 0
Total Amount
Rs. 300
TRANSACTION DETAILS
Transaction ID
AMEZNPKKA••0421
ADDITIONAL INFORMATION
Source Acc. Title
Ali Khan
Source Bank
Meezan Bank
Raast ID / IBAN
●●●●0765
Destination Acc. Title
ALI KHAAN
Channel
Raast`);
  assertEquals(r.amount, 300);
  assertEquals(r.direction, "in");
  assertEquals(r.transfer, true);
  assertEquals(r.occurredAt, "2026-12-17T23:04:00+05:00");
  assertEquals(r.txnKey, "nayapay:AMEZNPKKA••0421");
});

Deno.test("NayaPay retail spend, forwarded, HTML flattened", () => {
  const r = read(
    "someone@gmail.com",
    "Fwd: You spent Rs. 5,261.17 at INSAF CASH and CARRY 📱",
    "From: NayaPay <service@nayapay.com> Your retail transaction was successful INSAF CASH and CARRY Retail Transaction 12 Dec 2026, 10:41 PM - Rs. 5,261.17 AMOUNT DETAILS Transaction Amount Rs. 5,261.17 Service Fee (Incl. Tax) Rs. 0 Total Amount Rs. 5,261.17 TRANSACTION DETAILS Transaction ID 6b1d875cab0d94411c932351 ADDITIONAL INFORMATION Type of Transaction Retail Merchant Category Grocery Stores and Supermarkets Merchant Details INSAF CASH and CARRY Channel Raast",
  );
  assertEquals(r.amount, 5261.17);
  assertEquals(r.direction, "out");
  assertEquals(r.merchant, "INSAF CASH and CARRY");
  assertEquals(r.category, "Groceries");
  assertEquals(r.transfer, false);
});

Deno.test("NayaPay reversal is ignored", () => {
  assertEquals(
    readBankEmail("service@nayapay.com", "Your payment was reversed", "x"),
    "ignore",
  );
});

const MEEZAN_TAIL = `
Branch : MEEZAN DIGITAL CENTRE
Transaction Date : 11-Nov-2026
Transaction Time : 09:30
For Any Inquiry, Please do not hesitate to contact us at ••1331`;

Deno.test("Meezan debit adds the fee", () => {
  const r = read("no-reply@meezanbank.com", "", `Dear Customer,
PKR 30,000.00 sent from your account xxx0765 with the following details:
Beneficiary Account: : SARA AHMED JS-xxxBANK${MEEZAN_TAIL}
Fee: Fee: Rs.5.00`);
  assertEquals(r.amount, 30005);
  assertEquals(r.direction, "out");
  assertEquals(r.merchant, "SARA AHMED");
  assertEquals(r.account, "Meezan ••0765");
  assertEquals(r.occurredAt, "2026-11-11T09:30:00+05:00");
});

Deno.test("Meezan 'sent to NAME' form", () => {
  const r = read("no-reply@meezanbank.com", "", `PKR 50,000.00 sent to SARA AHMED (MBL AC from your account xxx0765 with the following details:
Mode : Fund Transfer${MEEZAN_TAIL}`);
  assertEquals(r.amount, 50000);
  assertEquals(r.merchant, "SARA AHMED");
});

Deno.test("Meezan credit names the sender", () => {
  const r = read("no-reply@meezanbank.com", "Credit Transaction Alert", `PKR 100,000.00 received to your account xxx0765 with the following details:
Beneficiary Account : M.ZAIN AC# RAAST PYMT PK91UNIL01090${MEEZAN_TAIL}`);
  assertEquals(r.amount, 100000);
  assertEquals(r.direction, "in");
  assertEquals(r.merchant, "M.ZAIN");
});

Deno.test("Meezan login alert is ignored", () => {
  assertEquals(
    readBankEmail(
      "no-reply@meezanbank.com",
      "Meezan Mobile Application Login Alert",
      "You have successfully logged on",
    ),
    "ignore",
  );
});

Deno.test("Easypaisa money transfer", () => {
  const r = read("e.statement@telenorbank.pk", "Easypaisa Money Transfer Receipt", `Transaction Successful
Hi ALI KHAN,
Money Transfer of Rs. 2600.0 on 05-Dec-2026 to Easypaisa was successful
TRANSACTION DETAILS
Transaction Type    Money Transfer to Easypaisa
Transaction ID    ••3012
Date & Time    05-Dec-2026 14:53:51
Sender Name    ALI KHAN
Sender Number    ••2729
Receiver Name    SARA AHMED
Receiver Number    ••7203
AMOUNT DETAILS
Transfer amount    Rs. 2600.0
Fee    Rs. 0.00
Total    Rs. 2600.0`);
  assertEquals(r.amount, 2600);
  assertEquals(r.direction, "out");
  assertEquals(r.merchant, "SARA AHMED");
  assertEquals(r.transfer, false);
  assertEquals(r.occurredAt, "2026-12-05T14:53:00+05:00");
});

Deno.test("Easypaisa new device is ignored; unknown senders go to the AI", () => {
  assertEquals(
    readBankEmail("e.statement@telenorbank.pk", "New Device Registered", "a new device"),
    "ignore",
  );
  assertEquals(readBankEmail("alerts@hbl.com", "Debit", "PKR 10 debited"), null);
});
