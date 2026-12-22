#!/usr/bin/env node
/**
 * Sends the sample event sequence to the Orders webhook, signed like the real sender:
 *   Orders-Signature = hex(HMAC_SHA256(key = "orders-takehome-2026", message = raw_body_bytes))
 *
 * Usage:
 *   node scripts/simulate/simulate-events.mjs --url <webhook-url> [--file events.json] [--delay 500] [--bad-signature]
 */
import { createHmac } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const SECRET = 'orders-takehome-2026';
const here = dirname(fileURLToPath(import.meta.url));

function parseArgs(argv) {
    const args = { file: join(here, 'sample-events.json'), delay: 500, badSignature: false };
    for (let i = 2; i < argv.length; i++) {
        const a = argv[i];
        if (a === '--url') args.url = argv[++i];
        else if (a === '--file') args.file = argv[++i];
        else if (a === '--delay') args.delay = Number(argv[++i]);
        else if (a === '--bad-signature') args.badSignature = true;
        else if (a === '--help' || a === '-h') args.help = true;
        else throw new Error(`Unknown argument: ${a}`);
    }
    return args;
}

export function sign(rawBody, secret = SECRET) {
    return createHmac('sha256', secret).update(rawBody).digest('hex');
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function main() {
    const args = parseArgs(process.argv);
    if (args.help || !args.url) {
        console.log(
            'Usage: node scripts/simulate/simulate-events.mjs --url <webhook-url> [--file events.json] [--delay ms] [--bad-signature]'
        );
        process.exit(args.help ? 0 : 1);
    }

    const events = JSON.parse(readFileSync(args.file, 'utf8'));
    let failures = 0;
    for (const [index, event] of events.entries()) {
        // Serialize once: the signature must cover the exact bytes that are sent.
        const rawBody = JSON.stringify(event);
        const signature = args.badSignature ? sign(rawBody, 'wrong-secret') : sign(rawBody);
        const response = await fetch(args.url, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'Orders-Signature': signature },
            body: rawBody
        });
        const text = await response.text();
        console.log(`#${index + 1} ${event.event.id} ${event.event.type} -> HTTP ${response.status} ${text}`);
        if (!response.ok) failures++;
        if (index < events.length - 1) await sleep(args.delay);
    }
    // With --bad-signature every request is expected to be rejected.
    const expectedFailures = args.badSignature ? events.length : 0;
    process.exit(failures === expectedFailures ? 0 : 1);
}

main().catch((error) => {
    console.error(error);
    process.exit(1);
});
