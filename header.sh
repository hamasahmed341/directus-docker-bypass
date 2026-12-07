APP="http://localhost:8089/items/pages"
TOK="Bearer DEV_TOKEN"

# 0. Baseline (koi header nahi) — FORBIDDEN hona chahiye
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK"

# 1. X-Forwarded-For
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Forwarded-For: 10.255.255.255"

# 2. X-Real-IP
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Real-IP: 10.255.255.255"

# 3. Forwarded
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "Forwarded: for=10.255.255.255"

# 4. CF-Connecting-IP
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "CF-Connecting-IP: 10.255.255.255"

# 5. True-Client-IP
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "True-Client-IP: 10.255.255.255"

# 6. X-Client-IP
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Client-IP: 10.255.255.255"

# 7. Multiple IPs (first/last order test)
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Forwarded-For: 10.255.255.255, 198.51.100.20"
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Forwarded-For: 198.51.100.20, 10.255.255.255"

# 8. Duplicate header
curl -s -o /dev/null -w "%{http_code}\n" "$APP" -H "Authorization: $TOK" -H "X-Forwarded-For: 10.255.255.255" -H "X-Forwarded-For: 198.51.100.20"