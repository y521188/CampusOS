// Package main provides the CampusOS Chaoxing attendance coordination API.
package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/lib/pq"
)

type server struct {
	db     *sql.DB
	prefix string
}

func main() {
	origin := os.Getenv("INVITE_ORIGIN")
	u, err := url.Parse(origin)
	dsn := os.Getenv("DATABASE_URL")
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || origin != "https://"+u.Host || dsn == "" {
		log.Fatal("set INVITE_ORIGIN (HTTPS origin) and DATABASE_URL")
	}
	db, err := sql.Open("postgres", dsn)
	if err != nil || db.Ping() != nil {
		log.Fatal("attendance database unavailable")
	}
	db.SetMaxOpenConns(16)
	srv := http.Server{Addr: "127.0.0.1:8080", Handler: server{db, origin + "/invite#"},
		ReadTimeout: 5 * time.Second, WriteTimeout: 15 * time.Second, IdleTimeout: 30 * time.Second}
	log.Fatal(srv.ListenAndServe())
}

func randomID() string {
	var b [32]byte
	rand.Read(b[:])
	return hex.EncodeToString(b[:])
}

func digest(s string) []byte {
	sum := sha256.Sum256([]byte(s))
	return sum[:]
}

var (
	key     = regexp.MustCompile("^[0-9a-f]{64}$")
	number  = regexp.MustCompile("^[1-9][0-9]{0,19}$")
	invalid = errors.New("invalid")
	denied  = errors.New("not authenticated")
)

type object map[string]any

func read(r *http.Request, value any) error {
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if dec.Decode(value) != nil || dec.Decode(new(any)) != io.EOF {
		return invalid
	}
	return nil
}

func (s server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	data, err := s.handle(r.WithContext(ctx))
	if err != nil {
		var pg *pq.Error
		code := http.StatusServiceUnavailable
		switch {
		case errors.Is(err, denied):
			code = 401
		case errors.Is(err, invalid):
			code = 400
		case errors.Is(err, sql.ErrNoRows):
			code = 404
		case errors.As(err, &pg) && (pg.Code == "23505" || pg.Code == "40001"):
			code = 409
		}
		w.WriteHeader(code)
		data = object{"error": http.StatusText(code)}
	}
	json.NewEncoder(w).Encode(data)
}

type request struct {
	*sql.Tx
	me      string
	session []byte
}

func (s server) handle(r *http.Request) (any, error) {
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || !key.MatchString(token) || len(r.Header.Values("Authorization")) != 1 {
		return nil, denied
	}
	if r.URL.RawQuery != "" {
		return nil, invalid
	}
	tx, err := s.db.BeginTx(r.Context(), nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	q := request{Tx: tx, session: digest(token)}
	err = q.QueryRow("SELECT actor FROM cx_session WHERE digest=$1 AND valid_until>clock_timestamp()", q.session).Scan(&q.me)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, denied
	}
	if err != nil {
		return nil, err
	}
	var output any
	switch r.Method + " " + r.URL.Path {
	case "POST /links":
		output, err = q.invite(s.prefix)
	case "POST /links/import":
		var input struct{ Link string }
		if read(r, &input) != nil {
			return nil, invalid
		}
		code, ok := strings.CutPrefix(input.Link, s.prefix)
		if !ok || !key.MatchString(code) {
			return nil, invalid
		}
		output, err = q.change(`UPDATE cx_link SET peer=$1,digest=NULL
    WHERE digest=$2 AND issuer<>$1 RETURNING id`, digest(code))
	case "GET /links":
		output, err = q.links()
	case "POST /batches":
		output, err = q.selectPeers(r)
	case "GET /batches":
		output, err = q.batches()
	default:
		var input struct{ ID, Activity string }
		if read(r, &input) != nil || !key.MatchString(input.ID) {
			return nil, invalid
		}
		switch r.Method + " " + r.URL.Path {
		case "POST /links/accept":
			output, err = q.change(`UPDATE cx_link SET active=true
    WHERE issuer=$1 AND id=$2 AND peer IS NOT NULL RETURNING id`, input.ID)
		case "POST /links/remove":
			output, err = q.change(`DELETE FROM cx_link WHERE $1 IN (issuer,peer) AND id=$2 RETURNING id`, input.ID)
		case "POST /batches/scan":
			output, err = q.scan(input.ID, input.Activity)
		case "POST /batches/confirm":
			output, err = q.confirm(input.ID)
		default:
			return nil, sql.ErrNoRows
		}
	}
	if err != nil {
		return nil, err
	}
	if err = q.lockSession(); err != nil {
		return nil, err
	}
	return output, q.Commit()
}

// Revalidate after waits and serialize logout with commit.
func (q request) lockSession() error {
	var valid bool
	err := q.QueryRow("SELECT valid_until>clock_timestamp() FROM cx_session WHERE digest=$1 AND actor=$2 FOR SHARE", q.session, q.me).Scan(&valid)
	if errors.Is(err, sql.ErrNoRows) || err == nil && !valid {
		return denied
	}
	return err
}

func (q request) change(statement string, arg any) (object, error) {
	var id string
	err := q.QueryRow(statement, q.me, arg).Scan(&id)
	return object{"id": id}, err
}

func (q request) invite(prefix string) (object, error) {
	code, id := randomID(), randomID()
	_, err := q.Exec("INSERT INTO cx_link(id,issuer,digest) VALUES($1,$2,$3)", id, q.me, digest(code))
	return object{"id": id, "link": prefix + code}, err
}

func (q request) links() (object, error) {
	rows, err := q.Query("SELECT id,issuer,coalesce(peer,''),active FROM cx_link WHERE $1 IN (issuer,peer) ORDER BY id", q.me)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	links := []object{}
	for rows.Next() {
		var id, a, b string
		var active bool
		if err := rows.Scan(&id, &a, &b, &active); err != nil {
			return nil, err
		}
		links = append(links, object{"id": id, "issuer": a, "peer": b, "active": active})
	}
	return object{"me": q.me, "links": links}, rows.Err()
}
