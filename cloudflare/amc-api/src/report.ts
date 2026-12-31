// A terminal event may fall outside the start event's window or platform.
// The operation-phase index limits the join to one terminal row per start.
export function featureSql(team: string | null): string {
  const teamFilter = team === null ? '?3 IS NULL' : 's.team_id=?3';
  return `WITH per_user AS (
    SELECT s.feature_id, s.subject_id,
      MAX(s.event_name IN ('feature.eligible_day','action.started')) AS eligible,
      COUNT(DISTINCT CASE WHEN s.event_name='action.started' THEN s.day END) AS days,
      SUM(s.event_name='feature.opened') AS opens,
      SUM(s.event_name='action.started') AS uses,
      COUNT(CASE WHEN e.event_name='action.completed' AND e.result_category!='verification_required' THEN 1 END) AS completed,
      COUNT(CASE WHEN e.event_name='action.failed' THEN 1 END) AS failed,
      COUNT(CASE WHEN e.event_name='action.cancelled' THEN 1 END) AS cancelled,
      COUNT(CASE WHEN s.event_name='action.started' AND
        (e.operation_id IS NULL OR e.result_category='verification_required') THEN 1 END) AS unresolved,
      MAX(s.received_at) AS received
    FROM analytics_events s
    LEFT JOIN analytics_events e
      ON s.event_name='action.started' AND e.subject_id=s.subject_id
      AND e.operation_id=s.operation_id AND e.phase='terminal' AND e.occurred_at<=?2
    WHERE s.occurred_at>=?1 AND s.occurred_at<=?2 AND ${teamFilter}
      AND (?4 IS NULL OR s.platform=?4)
    GROUP BY s.feature_id, s.subject_id
  )
  SELECT feature_id, SUM(eligible) AS eligible_users, SUM(days>0) AS users,
    SUM(opens) AS opens, SUM(uses) AS uses, SUM(completed) AS completed,
    SUM(failed) AS failed, SUM(cancelled) AS cancelled, SUM(unresolved) AS unresolved,
    SUM(days>=2) AS returning_users, MAX(received) AS last_received_at
  FROM per_user GROUP BY feature_id`;
}
