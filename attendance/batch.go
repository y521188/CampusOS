package main

import (
	"database/sql"
	"net/http"
)

// Freeze link IDs (not just actor IDs). Removing a link cascades to its
// choices, so re-pairing cannot resurrect old requests or read old results.
func (q request) selectPeers(r *http.Request) (object, error) {
	var in struct {
		Course string
		Links  []string
	}
	if read(r, &in) != nil || !number.MatchString(in.Course) || len(in.Links) > 20 {
		return nil, invalid
	}
	id := randomID()
	_, err := q.Exec("INSERT INTO cx_batch(id,owner_id,course,expected) VALUES($1,$2,$3,$4)", id, q.me, in.Course, len(in.Links))
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	for _, link := range in.Links {
		if !key.MatchString(link) || seen[link] {
			return nil, invalid
		}
		seen[link] = true
		var member string
		err = q.QueryRow(`SELECT CASE WHEN issuer=$1 THEN peer ELSE issuer END
   FROM cx_link WHERE id=$2 AND active AND $1 IN (issuer,peer) FOR SHARE`, q.me, link).Scan(&member)
		if err != nil {
			return nil, err
		}
		_, err = q.Exec("INSERT INTO cx_choice(batch,link_id,member) VALUES($1,$2,$3)", id, link, member)
		if err != nil {
			return nil, err
		}
	}
	return object{"id": id}, nil
}

// Accept only the public activity ID. Only the trusted platform reader
// can attest the current user's course, open window and attendance.
func (q request) scan(id, activity string) (object, error) {
	if !number.MatchString(activity) {
		return nil, invalid
	}
	var expected int
	var course string
	err := q.QueryRow(`SELECT course,expected FROM cx_batch
  WHERE id=$1 AND owner_id=$2 AND activity IS NULL FOR UPDATE`, id, q.me).Scan(&course, &expected)
	if err != nil {
		return nil, err
	}
	var count int
	err = q.QueryRow(`SELECT count(*) FROM
    (SELECT member FROM cx_choice WHERE batch=$1 FOR SHARE) c`, id).Scan(&count)
	if err != nil {
		return nil, err
	}
	if count != expected {
		return nil, sql.ErrNoRows
	}
	err = q.QueryRow(`UPDATE cx_batch SET activity=$1 WHERE id=$2 AND EXISTS
  (SELECT FROM cx_activity WHERE actor=$3 AND course=$4 AND activity=$1
   AND closes>clock_timestamp()) AND EXISTS
  (SELECT FROM cx_scan WHERE batch=$2 AND activity=$1 AND session_digest=$5
   AND valid_until>clock_timestamp()) RETURNING id`, activity, id, q.me, course, q.session).Scan(&id)
	return object{"id": id}, err
}

// Confirmation is consent to disclose one's own result for this activity.
// It can never change the platform's signed flag.
func (q request) confirm(id string) (object, error) {
	return q.change(`UPDATE cx_choice c SET confirmed=true
  FROM cx_batch b,cx_activity a WHERE b.id=$2 AND c.batch=b.id AND c.member=$1
  AND a.actor=$1 AND a.course=b.course AND a.activity=b.activity
  AND a.closes>clock_timestamp() RETURNING b.id`, id)
}

func (q request) batches() (object, error) {
	// Non-owners see only their own invitations, never the other invitees.
	rows, err := q.Query(`WITH people AS (
   SELECT id AS batch,owner_id AS actor,true AS consent FROM cx_batch WHERE owner_id=$1
   UNION ALL
   SELECT c.batch,c.member,c.confirmed FROM cx_choice c JOIN cx_batch b ON b.id=c.batch
   WHERE b.owner_id=$1 OR c.member=$1
 )
 SELECT p.batch,b.owner_id,b.course,b.activity,p.actor,
  CASE WHEN NOT p.consent THEN 'invited'
       WHEN a.signed THEN 'verified'
       WHEN a.closes<=clock_timestamp() THEN 'closed'
       ELSE 'awaiting_receipt' END
 FROM people p JOIN cx_batch b ON b.id=p.batch
 LEFT JOIN cx_activity a ON a.actor=p.actor AND a.course=b.course AND a.activity=b.activity
 WHERE b.activity IS NOT NULL AND (b.owner_id=$1 OR a.actor IS NOT NULL)
 ORDER BY p.batch,p.actor`, q.me)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	results := []object{}
	for rows.Next() {
		var id, owner, course, activity, actor, state string
		if err := rows.Scan(&id, &owner, &course, &activity, &actor, &state); err != nil {
			return nil, err
		}
		results = append(results, object{"id": id, "owner": owner, "course": course, "activity": activity, "actor": actor, "state": state})
	}
	return object{"results": results}, rows.Err()
}
