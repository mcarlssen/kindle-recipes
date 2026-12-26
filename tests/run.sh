#!/bin/sh
# Needs luajit, lua-sec, lua-socket, lua-cjson, node and openssl.
set -e
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'kill $server $mail $mail2 2>/dev/null; rm -rf "$t"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=test-ca -keyout "$t/ca.key" -out "$t/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj /CN=localhost -keyout "$t/server.key" -out "$t/server.csr" 2>/dev/null
echo subjectAltName=DNS:localhost > "$t/ext"
openssl x509 -req -in "$t/server.csr" -CA "$t/ca.crt" -CAkey "$t/ca.key" -CAcreateserial -days 2 -extfile "$t/ext" -out "$t/server.crt" 2>/dev/null
mkdir "$t/recipes"
echo '<script type="application/ld+json">{"@type":"Recipe","name":"Soup","recipeIngredient":["1 cup water"]}</script>' > "$t/recipes/soup.html"
echo '<p>nothing</p>' > "$t/recipes/empty.html"
luajit tests/recipe_test.lua "$PWD"
printf '\377\330\377\341\000\044Exif\000\000II*\000\010\000\000\000\001\000\022\001\003\000\001\000\000\000\006\000\000\000' > "$t/photo.jpg"
mkdir "$t/recipe-photos"
node tests/server.mjs "$t" > "$t/log" & server=$!
node tests/mail.mjs "$t" > "$t/log2" & mail=$!
node tests/mail.mjs "$t" photos > "$t/log3" & mail2=$!
until grep -q ready "$t/log" && grep -q ready "$t/log2" && grep -q ready "$t/log3"; do sleep 0.1; done
luajit tests/plugin_test.lua "$PWD" "$t"
