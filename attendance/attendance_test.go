package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestPairAndScan(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("requires a disposable PostgreSQL database")
	}
	schema := "test_" + randomID()[:16]
	db, err := sql.Open("postgres", dsn+" search_path="+schema)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	exec := func(s string, args ...any) {
		t.Helper()
		if _, err := db.Exec(s, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec("CREATE SCHEMA " + schema)
	defer db.Exec("DROP SCHEMA " + schema + " CASCADE")
	ddl, err := os.ReadFile("schema.sql")
	if err != nil {
		t.Fatal(err)
	}
	exec(string(ddl))
	api := server{db, "https://campus.example/invite#"}
	keys := map[string]string{}
	for _, user := range []string{"a", "b", "c", "d"} {
		keys[user] = randomID()
		exec("INSERT INTO cx_session VALUES($1,$2,now()+interval '1 hour')", digest(keys[user]), user)
		exec("INSERT INTO cx_activity VALUES($1,'42','77',now()+interval '1 hour',false)", user)
	}
	do := func(user, path string, in object, want int) object {
		t.Helper()
		body, _ := json.Marshal(in)
		method := "POST"
		if in == nil {
			method = "GET"
		}
		req := httptest.NewRequest(method, path, bytes.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+keys[user])
		res := httptest.NewRecorder()
		api.ServeHTTP(res, req)
		var out object
		if res.Code != want || json.Unmarshal(res.Body.Bytes(), &out) != nil || res.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s %s got %d want %d", user, path, res.Code, want)
		}
		return out
	}
	do("unknown", "/links", nil, 401)
	expired := do("a", "/links", object{}, 200)
	do("a", "/links/remove", object{"id": expired["id"]}, 200)
	do("b", "/links/import", object{"link": expired["link"]}, 404)
	pair := func(friend string) string {
		t.Helper()
		made := do(friend, "/links", object{}, 200)
		id := made["id"].(string)
		link := object{"link": made["link"]}
		do(friend, "/links/import", link, 404)
		do("b", "/links/import", link, 200)
		do("c", "/links/import", link, 404)
		do("b", "/links/accept", object{"id": id}, 404)
		do("b", "/batches", object{"course": "42", "links": []string{id}}, 404)
		do(friend, "/links/accept", object{"id": id}, 200)
		return id
	}
	a, c := pair("a"), pair("c")
	if len(do("b", "/links", nil, 200)["links"].([]any)) != 2 {
		t.Fatal("links")
	}
	pick := object{"course": "42", "links": []string{a, c}}
	do("d", "/batches", pick, 404)
	do("b", "/batches", object{"course": "42", "links": []string{a, a}}, 400)
	selection := do("b", "/batches", pick, 200)
	scan := object{"id": selection["id"], "activity": "77"}
	verify := func(user string) {
		exec("INSERT INTO cx_scan VALUES($1,$2,'77',now()+interval '1 minute')", scan["id"], digest(keys[user]))
	}
	verify("b")
	do("a", "/batches/scan", scan, 404)
	do("b", "/batches/scan", object{"id": selection["id"], "activity": "78"}, 404)
	do("d", "/links/remove", object{"id": a}, 404)
	do("a", "/links/remove", object{"id": a}, 200)
	a = pair("a")
	do("b", "/batches/scan", scan, 404) // old selection stays invalid
	pick["links"] = []string{a, c}
	selection = do("b", "/batches", pick, 200)
	scan["id"] = selection["id"]
	do("b", "/batches/scan", scan, 404) // public activity ID alone is not proof
	verify("a")
	do("b", "/batches/scan", scan, 404)
	exec("DELETE FROM cx_scan WHERE batch=$1", scan["id"])
	verify("b")
	exec("UPDATE cx_scan SET valid_until=now() WHERE batch=$1", scan["id"])
	do("b", "/batches/scan", scan, 404)
	exec("DELETE FROM cx_scan WHERE batch=$1", scan["id"])
	verify("b")
	do("b", "/batches/scan", scan, 200)
	do("b", "/batches/scan", scan, 404)
	do("d", "/batches/confirm", selection, 404)
	do("a", "/batches/confirm", object{"id": selection["id"], "signed": true}, 400)
	state := func(user string) string {
		rows, _ := json.Marshal(do(user, "/batches", nil, 200)["results"])
		return string(rows)
	}
	exec("UPDATE cx_activity SET signed=true WHERE actor='c'")
	if strings.Contains(state("b"), "verified") || state("d") != "[]" || strings.Count(state("a"), "actor") != 1 {
		t.Fatal("privacy")
	}
	do("a", "/batches/confirm", selection, 200)
	do("c", "/batches/confirm", selection, 200)
	if strings.Count(state("b"), "verified") != 1 {
		t.Fatal("confirmation must not sign")
	}
	exec("UPDATE cx_activity SET signed=true WHERE actor='a'")
	if strings.Count(state("b"), "verified") != 2 {
		t.Fatal("receipt")
	}
	do("b", "/links/remove", object{"id": a}, 200)
	if state("a") != "[]" || strings.Count(state("b"), "verified") != 1 {
		t.Fatal("revocation")
	}
	scan["id"] = do("b", "/batches", object{"course": "42", "links": []string{c}}, 200)["id"]
	verify("b")
	do("b", "/batches/scan", scan, 200)
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	q := request{tx, "b", digest(keys["b"])}
	if q.lockSession() != nil {
		t.Fatal("session")
	}
	if _, e := db.Exec("SELECT FROM cx_session WHERE actor='b' FOR UPDATE NOWAIT"); e == nil {
		t.Fatal("logout may race commit")
	}
	tx.Rollback()
	exec("DELETE FROM cx_session WHERE actor='b'")
	do("b", "/links", nil, 401)

	// Race two independent recipients against exactly one invite.
	invite := do("a", "/links", object{}, 200)
	data, _ := json.Marshal(object{"link": invite["link"]})
	codes := make(chan int, 2)
	for _, user := range []string{"c", "d"} {
		go func() {
			req := httptest.NewRequest("POST", "/links/import", bytes.NewReader(data))
			req.Header.Set("Authorization", "Bearer "+keys[user])
			res := httptest.NewRecorder()
			api.ServeHTTP(res, req)
			codes <- res.Code
		}()
	}
	x, y := <-codes, <-codes
	if !(x == 200 && y == 404 || x == 404 && y == 200) {
		t.Fatal(x, y)
	}
}
