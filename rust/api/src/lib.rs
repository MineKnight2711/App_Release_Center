//! D1 feature reports. Parameters are always bound by the Worker.
//! A terminal can precede a start or fall outside its day/platform filter.
//! The unique (subject_id,operation_id,phase) index limits the join to one row.
#![cfg_attr(target_arch = "wasm32", no_std)]

#[cfg(target_arch = "wasm32")]
#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

macro_rules! report {
    ($scope:literal) => {
        concat!("WITH per_user AS (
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
          WHERE s.occurred_at>=?1 AND s.occurred_at<=?2 ",$scope,"
            AND (?4 IS NULL OR s.platform=?4)
          GROUP BY s.feature_id,s.subject_id
        )
        SELECT feature_id,SUM(eligible) AS eligible_users,SUM(days>0) AS users,
          SUM(opens) AS opens,SUM(uses) AS uses,SUM(completed) AS completed,
          SUM(failed) AS failed,SUM(cancelled) AS cancelled,SUM(unresolved) AS unresolved,
          SUM(days>=2) AS returning_users,MAX(received) AS last_received_at
        FROM per_user GROUP BY feature_id")
    }
}

fn query(team: u32) -> &'static str {
    if team == 0 {
        report!("AND ?3 IS NULL")
    } else {
        report!("AND s.team_id=?3")
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn sql_ptr(team: u32) -> *const u8 {
    query(team).as_ptr()
}
#[unsafe(no_mangle)]
pub extern "C" fn sql_len(team: u32) -> usize {
    query(team).len()
}
#[unsafe(no_mangle)]
pub extern "C" fn valid_days(days: u32) -> u32 {
    matches!(days, 7 | 30 | 90) as u32
}

#[test]
fn filters_are_bounded() {
    assert!(query(1).contains("s.team_id=?3"));
    assert!(query(0).contains("?3 IS NULL"));
    assert_eq!(valid_days(365), 0);
    assert_eq!(valid_days(30), 1);
}
