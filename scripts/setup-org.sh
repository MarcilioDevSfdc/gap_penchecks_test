#!/usr/bin/env bash
# Deploys the project to the target org, wires up the permission sets, and points the
# Orders API mock at THIS org's own site domain (Remote Site + Api_Base_Url__c).
#
# Usage:   scripts/setup-org.sh [org-alias]            (default: paychecks-dev)
# Options: ALERT_EMAIL=you@example.com scripts/setup-org.sh <org-alias>
#          Sets Alert_Email__c. If omitted, the value already in the org is kept.
set -euo pipefail
ORG="${1:-paychecks-dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECORD="$ROOT/force-app/main/default/customMetadata/Orders_Integration_Setting.Default.md-meta.xml"

first_value() { # reads sf --json output on stdin, prints the first value of the given field
  python3 -c "
import sys, json
try:
    records = json.load(sys.stdin)['result']['records']
    print(records[0]['$1'] if records and records[0].get('$1') else '')
except Exception:
    print('')"
}

# 1. Remember the Alert Email already in the org: the project record has it blank, so a deploy would erase it.
EXISTING_ALERT=$(sf data query -o "$ORG" --json \
  -q "SELECT Alert_Email__c FROM Orders_Integration_Setting__mdt WHERE DeveloperName='Default'" 2>/dev/null \
  | first_value Alert_Email__c || true)
ALERT_EMAIL="${ALERT_EMAIL:-$EXISTING_ALERT}"

# 2. Deploy the project.
sf project deploy start -o "$ORG"

# 3. Permission sets.
ADMIN=$(sf org display -o "$ORG" --json | python3 -c "import sys,json;print(json.load(sys.stdin)['result']['username'])")
sf org assign permset -o "$ORG" -n Penchecks_Access || true

GUEST=$(sf data query -o "$ORG" --json \
  -q "SELECT Username FROM User WHERE UserType='Guest' AND Name LIKE 'Orders Webhook%' LIMIT 1" \
  | first_value Username)
if [ -n "$GUEST" ]; then
  sf org assign permset -o "$ORG" -n Orders_Webhook_Guest --on-behalf-of "$GUEST" || true
else
  echo "Site guest user not found. Check that the Orders_Webhook site is active." >&2
fi

# 4. Point the Remote Site and the API base URL at this org's own site domain.
DOMAIN=$(sf data query -o "$ORG" --json -q "SELECT Domain FROM Domain WHERE Domain LIKE '%salesforce-sites.com' LIMIT 1" \
  | first_value Domain)
if [ -z "$DOMAIN" ]; then
  echo "Site domain not found in $ORG. Update Remote Site 'Orders_API' and Api_Base_Url__c by hand." >&2
  exit 1
fi
SITE_URL="https://$DOMAIN"
API_BASE_URL="$SITE_URL/orders/services/apexrest/orders-mock/v1"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/mdapi/remoteSiteSettings" "$WORK/mdapi/customMetadata"

cat > "$WORK/mdapi/remoteSiteSettings/Orders_API.remoteSite" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<RemoteSiteSetting xmlns="http://soap.sforce.com/2006/04/metadata">
    <disableProtocolSecurity>false</disableProtocolSecurity>
    <isActive>true</isActive>
    <url>$SITE_URL</url>
</RemoteSiteSetting>
EOF

# Same record as the project, with only the base URL (and the alert email) changed.
SITE_API_BASE_URL="$API_BASE_URL" SITE_ALERT_EMAIL="$ALERT_EMAIL" python3 - "$RECORD" "$WORK/mdapi/customMetadata/Orders_Integration_Setting.Default.md" <<'PY'
import os, re, sys
from xml.sax.saxutils import escape
src, dest = sys.argv[1], sys.argv[2]
xml = open(src).read()
base = escape(os.environ["SITE_API_BASE_URL"])
xml = re.sub(r"(<field>Api_Base_Url__c</field><value xsi:type=\"xsd:string\">)[^<]*(</value>)", lambda m: m.group(1) + base + m.group(2), xml)
email = os.environ.get("SITE_ALERT_EMAIL", "")
if email:
    entry = '<values><field>Alert_Email__c</field><value xsi:type="xsd:string">' + escape(email) + "</value></values>"
    xml = re.sub(r"<values><field>Alert_Email__c</field>.*?</values>", lambda m: entry, xml, flags=re.S)
open(dest, "w").write(xml)
PY

cat > "$WORK/mdapi/package.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<Package xmlns="http://soap.sforce.com/2006/04/metadata">
    <types><members>Orders_API</members><name>RemoteSiteSetting</name></types>
    <types><members>Orders_Integration_Setting.Default</members><name>CustomMetadata</name></types>
    <version>66.0</version>
</Package>
EOF

sf project deploy start -o "$ORG" --metadata-dir "$WORK/mdapi" --wait 10

echo
echo "Org         : $ORG"
echo "Admin user  : $ADMIN"
echo "Site domain : $SITE_URL"
echo "API base URL: $API_BASE_URL"
echo "Webhook URL : $SITE_URL/orders/services/apexrest/subscription"
if [ -z "$ALERT_EMAIL" ]; then
  echo "Alert email : NOT SET. Run again with ALERT_EMAIL=you@example.com or edit the Default record."
else
  echo "Alert email : $ALERT_EMAIL"
fi
echo "Next: Setup > Deliverability > All email (needed for the alert email)."
