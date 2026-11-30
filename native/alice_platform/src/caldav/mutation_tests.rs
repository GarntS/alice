use super::*;
use crate::caldav::{TaskFieldEdit, TaskPriority, ical::parse_vtodo_resource};
use std::sync::atomic::AtomicUsize;
use url::Url;
use wiremock::{
    Mock, MockServer, ResponseTemplate,
    matchers::{method, path},
};

async fn core(server: &MockServer, cache_path: PathBuf) -> RuntimeCore {
    let collection = Url::parse(&format!("{}/tasks/", server.uri())).unwrap();
    let href = collection.join("one.ics").unwrap();
    let config = ValidatedCalDavConfig::for_test(
        collection.clone(),
        "alice",
        "secret-token",
        vec![collection.clone()],
    );
    let source = "BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:one\r\nSUMMARY:Original\r\nPRIORITY:4\r\nEND:VTODO\r\nEND:VCALENDAR\r\n";
    let resource = parse_vtodo_resource(source, &collection, &href, "Work", Some("\"one\"".into()))
        .unwrap()
        .unwrap();
    let mut state = super::super::CalDavCacheModel::default();
    state.resources.insert(href.to_string(), resource);
    let (trigger, _) = mpsc::channel(100);
    RuntimeCore {
        client: CalDavClient::new_for_test(config).unwrap(),
        provider: CalDavCacheProvider::new(state),
        cache_path,
        trigger,
        resource_locks: Mutex::new(BTreeMap::new()),
        refresh_gate: RwLock::new(()),
        reconcile: Mutex::new(()),
    }
}

#[tokio::test]
async fn field_conflict_retry_preserves_server_changes_and_persists() {
    let server = MockServer::start().await;
    let dir = tempfile::tempdir().unwrap();
    let mut core = core(&server, dir.path().join("cache.json")).await;
    let (trigger, mut snapshots) = mpsc::channel(10);
    core.trigger = trigger;
    let resource = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    let server_source = resource
        .icalendar
        .replace("PRIORITY:4", "PRIORITY:2\r\nX-SERVER:keep");
    Mock::given(method("GET"))
        .respond_with(
            ResponseTemplate::new(200)
                .insert_header("etag", "\"two\"")
                .set_body_string(server_source),
        )
        .mount(&server)
        .await;
    let calls = Arc::new(AtomicUsize::new(0));
    let count = calls.clone();
    Mock::given(method("PUT"))
        .respond_with(move |request: &wiremock::Request| {
            if count.fetch_add(1, Ordering::SeqCst) == 0 {
                ResponseTemplate::new(412)
            } else {
                let body = String::from_utf8(request.body.clone()).unwrap();
                assert!(body.contains("X-SERVER:keep"));
                assert!(body.contains("PRIORITY:2"));
                assert!(body.contains("SUMMARY:Edited"));
                ResponseTemplate::new(200)
                    .insert_header("etag", "\"three\"")
                    .set_body_string(body)
            }
        })
        .mount(&server)
        .await;
    core.mutate_task(
        resource.identity,
        None,
        Some(TaskFieldEdit {
            title: Some("Edited".into()),
            ..Default::default()
        }),
    )
    .await
    .unwrap();
    assert_eq!(calls.load(Ordering::SeqCst), 2);
    assert!(matches!(snapshots.try_recv(), Ok(Trigger::Event)));
    let state = core.provider.persisted_state();
    let task = state
        .resources
        .values()
        .next()
        .unwrap()
        .task
        .as_ref()
        .unwrap();
    assert_eq!(task.title, "Edited");
    assert_eq!(task.priority, TaskPriority::Urgent);
    let CacheLoad::Loaded(restarted) = load_cache(&core.cache_path).unwrap() else {
        panic!("cache missing")
    };
    assert_eq!(restarted.resources, state.resources);
}

#[tokio::test]
async fn empty_write_response_refetches_authoritative_fields_and_transport_errors_are_redacted() {
    let server = MockServer::start().await;
    let dir = tempfile::tempdir().unwrap();
    let core = core(&server, dir.path().join("cache.json")).await;
    let resource = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    Mock::given(method("PUT"))
        .respond_with(ResponseTemplate::new(204))
        .mount(&server)
        .await;
    let source = resource
        .icalendar
        .replace("SUMMARY:Original", "SUMMARY:Server normalized");
    Mock::given(method("GET"))
        .respond_with(
            ResponseTemplate::new(200)
                .insert_header("etag", "\"confirmed\"")
                .set_body_string(source),
        )
        .mount(&server)
        .await;
    core.mutate_task(
        resource.identity.clone(),
        None,
        Some(TaskFieldEdit {
            title: Some("Requested".into()),
            ..Default::default()
        }),
    )
    .await
    .unwrap();
    let confirmed = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    assert_eq!(confirmed.task.as_ref().unwrap().title, "Server normalized");
    assert_eq!(confirmed.etag.as_deref(), Some("\"confirmed\""));
    drop(server);
    // A URL on an unavailable local port exercises the same redacted transport path.
    let mut unavailable = resource;
    unavailable.identity.resource_href = "http://127.0.0.1:1/tasks/one.ics".into();
    let principal = Url::parse("http://127.0.0.1:1/tasks/").unwrap();
    unavailable.identity.collection_href = principal.to_string();
    let client = CalDavClient::new_for_test(ValidatedCalDavConfig::for_test(
        principal.clone(),
        "alice",
        "secret-token",
        vec![principal],
    ))
    .unwrap();
    let error = client
        .mutate_task_fields(&unavailable, &TaskFieldEdit::default(), "Work")
        .await
        .unwrap_err();
    assert!(!error.to_string().contains("secret-token"));
}

#[tokio::test]
async fn refresh_cannot_overwrite_a_newer_confirmed_field_write() {
    let server = MockServer::start().await;
    let dir = tempfile::tempdir().unwrap();
    let core = Arc::new(core(&server, dir.path().join("cache.json")).await);
    let resource = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    let principal = format!("{}/tasks/", server.uri());
    let prop = "<d:current-user-principal><d:href>/principal/</d:href></d:current-user-principal><c:calendar-home-set><d:href>/home/</d:href></c:calendar-home-set>";
    Mock::given(method("PROPFIND")).and(path("/tasks/"))
        .respond_with(ResponseTemplate::new(207).set_body_string(format!("<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:href>{principal}</d:href><d:propstat><d:prop>{prop}</d:prop></d:propstat></d:response></d:multistatus>"))).mount(&server).await;
    Mock::given(method("PROPFIND")).and(path("/principal/"))
        .respond_with(ResponseTemplate::new(207).set_body_string(format!("<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:href>{principal}</d:href><d:propstat><d:prop>{prop}</d:prop></d:propstat></d:response></d:multistatus>"))).mount(&server).await;
    Mock::given(method("PROPFIND")).and(path("/home/"))
        .respond_with(ResponseTemplate::new(207).set_body_string("<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:href>/tasks/</d:href><d:propstat><d:prop><d:displayname>Work</d:displayname><d:resourcetype><d:collection/><c:calendar/></d:resourcetype><c:supported-calendar-component-set><c:comp name=\"VTODO\"/></c:supported-calendar-component-set></d:prop></d:propstat></d:response></d:multistatus>")).mount(&server).await;
    let stale = resource.icalendar.replace("PRIORITY:4", "PRIORITY:2");
    Mock::given(method("REPORT")).respond_with(ResponseTemplate::new(207)
        .set_delay(std::time::Duration::from_millis(40))
        .set_body_string(format!("<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:href>/tasks/one.ics</d:href><d:propstat><d:prop><d:getetag>&quot;server&quot;</d:getetag><c:calendar-data><![CDATA[{stale}]]></c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>"))).mount(&server).await;
    Mock::given(method("PUT"))
        .respond_with(|request: &wiremock::Request| {
            ResponseTemplate::new(200)
                .insert_header("etag", "\"newer\"")
                .set_body_bytes(request.body.clone())
        })
        .mount(&server)
        .await;
    let refresh = {
        let core = core.clone();
        tokio::spawn(async move { core.refresh(false).await })
    };
    tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    core.mutate_task(
        resource.identity,
        None,
        Some(TaskFieldEdit {
            title: Some("Newer write".into()),
            ..Default::default()
        }),
    )
    .await
    .unwrap();
    refresh.await.unwrap();
    let confirmed = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    assert_eq!(confirmed.task.as_ref().unwrap().title, "Newer write");
    assert_eq!(
        confirmed.task.as_ref().unwrap().priority,
        TaskPriority::Urgent
    );
    assert_eq!(confirmed.etag.as_deref(), Some("\"newer\""));
}

#[tokio::test]
async fn writes_serialize_and_refresh_waits_for_reconciliation() {
    let server = MockServer::start().await;
    let dir = tempfile::tempdir().unwrap();
    let core = Arc::new(core(&server, dir.path().join("cache.json")).await);
    Mock::given(method("PUT"))
        .and(path("/tasks/one.ics"))
        .respond_with(|request: &wiremock::Request| {
            ResponseTemplate::new(200)
                .insert_header("etag", "\"next\"")
                .set_delay(std::time::Duration::from_millis(20))
                .set_body_bytes(request.body.clone())
        })
        .mount(&server)
        .await;
    let identity = core
        .provider
        .persisted_state()
        .resources
        .values()
        .next()
        .unwrap()
        .identity
        .clone();
    let a = core.mutate_task(
        identity.clone(),
        None,
        Some(TaskFieldEdit {
            title: Some("Edited".into()),
            ..Default::default()
        }),
    );
    let b = core.mutate_task(
        identity.clone(),
        None,
        Some(TaskFieldEdit {
            priority: Some(TaskPriority::DoNow),
            ..Default::default()
        }),
    );
    let c = core.mutate_task(identity, Some(true), None);
    let (a, b, c) = tokio::join!(a, b, c);
    a.unwrap();
    b.unwrap();
    c.unwrap();
    let state = core.provider.persisted_state();
    let task = state
        .resources
        .values()
        .next()
        .unwrap()
        .task
        .as_ref()
        .unwrap();
    assert_eq!(task.title, "Edited");
    assert_eq!(task.priority, TaskPriority::DoNow);
    assert_eq!(task.status, crate::caldav::TaskStatus::Completed);
    let guard = core.refresh_gate.read().await;
    assert!(
        tokio::time::timeout(
            std::time::Duration::from_millis(5),
            core.refresh_gate.write()
        )
        .await
        .is_err()
    );
    drop(guard);
    assert!(core.refresh_gate.try_write().is_ok());
}

#[tokio::test]
async fn failures_do_not_publish_or_persist_requested_values() {
    for status in [412, 500] {
        let server = MockServer::start().await;
        let dir = tempfile::tempdir().unwrap();
        let core = core(&server, dir.path().join("cache.json")).await;
        let resource = core
            .provider
            .persisted_state()
            .resources
            .into_values()
            .next()
            .unwrap();
        Mock::given(method("PUT"))
            .respond_with(ResponseTemplate::new(status))
            .mount(&server)
            .await;
        Mock::given(method("GET"))
            .respond_with(
                ResponseTemplate::new(200)
                    .insert_header("etag", "\"two\"")
                    .set_body_string(resource.icalendar.clone()),
            )
            .mount(&server)
            .await;
        let err = core
            .mutate_task(
                resource.identity.clone(),
                None,
                Some(TaskFieldEdit {
                    title: Some("Edited".into()),
                    ..Default::default()
                }),
            )
            .await
            .unwrap_err();
        assert!(!err.to_string().contains("secret-token"));
        assert_eq!(
            core.provider
                .persisted_state()
                .resources
                .values()
                .next()
                .unwrap(),
            &resource
        );
        assert!(!core.cache_path.exists());
        let mut missing = resource.clone();
        missing.etag = None;
        assert!(
            core.client
                .mutate_task_fields(&missing, &TaskFieldEdit::default(), "Work")
                .await
                .unwrap_err()
                .to_string()
                .contains("ETag")
        );
    }
    let server = MockServer::start().await;
    let dir = tempfile::tempdir().unwrap();
    let core = core(&server, dir.path().to_path_buf()).await;
    let resource = core
        .provider
        .persisted_state()
        .resources
        .into_values()
        .next()
        .unwrap();
    Mock::given(method("PUT"))
        .respond_with(|request: &wiremock::Request| {
            ResponseTemplate::new(200)
                .insert_header("etag", "\"next\"")
                .set_body_bytes(request.body.clone())
        })
        .mount(&server)
        .await;
    assert!(
        core.mutate_task(
            resource.identity.clone(),
            None,
            Some(TaskFieldEdit {
                title: Some("Edited".into()),
                ..Default::default()
            })
        )
        .await
        .is_err()
    );
    assert_eq!(
        core.provider
            .persisted_state()
            .resources
            .values()
            .next()
            .unwrap(),
        &resource
    );
}
