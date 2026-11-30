use super::ical::*;
use super::models::TaskFieldEdit;

fn calendar(properties: &str) -> String {
    format!(
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:one\r\nSUMMARY:Title\r\n{properties}END:VTODO\r\nEND:VCALENDAR\r\n"
    )
}

#[test]
fn title_patch_removes_old_folds_and_preserves_every_unrequested_byte_including_raw_priority() {
    let source = calendar(
        "PRIORITY:4\r\nDESCRIPTION:keep\\, all\\; content\r\n continuation\r\nX-UNKNOWN:keep\r\n",
    )
    .replace("SUMMARY:Title\r\n", "SUMMARY:Original\r\n folded\r\n");
    let patched = patch_vtodo_fields(
        &source,
        &TaskFieldEdit {
            title: Some("Edited".into()),
            ..Default::default()
        },
    )
    .unwrap();
    assert_eq!(
        patched.replace("SUMMARY:Edited\r\n", ""),
        source.replace("SUMMARY:Original\r\n folded\r\n", "")
    );
}

#[test]
fn date_edits_validate_start_and_preserve_unrelated_bytes() {
    let edit = TaskFieldEdit {
        due_date: Some("2026-07-21".into()),
        ..Default::default()
    };
    for due in ["", "DUE;VALUE=DATE:20260701\r\n"] {
        let source = calendar(&format!(
            "{due}DTSTART;VALUE=DATE:20260720\r\nCREATED:20260101T120000Z\r\nX-UNKNOWN:preserve\r\n"
        ));
        let patched = patch_vtodo_fields(&source, &edit).unwrap();
        assert!(patched.contains("DUE;VALUE=DATE:20260721\r\n"));
        assert!(patched.contains(
            "DTSTART;VALUE=DATE:20260720\r\nCREATED:20260101T120000Z\r\nX-UNKNOWN:preserve\r\n"
        ));
    }
    for start in [
        "DTSTART;VALUE=DATE:20260722\r\n",
        "DTSTART:20260720T120000Z\r\n",
    ] {
        assert!(patch_vtodo_fields(&calendar(start), &edit).is_err());
    }
    for invalid in ["2026-02-30", "2026-7-21", "secret", ""] {
        assert!(
            patch_vtodo_fields(
                &calendar(""),
                &TaskFieldEdit {
                    due_date: Some(invalid.into()),
                    ..Default::default()
                }
            )
            .is_err()
        );
    }
}
