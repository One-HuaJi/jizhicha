package com.one.huaji

import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EvaluationOriginTest {
    private val host = "jpv2-2.mycospxk.com"

    @Test
    fun assistanceRequiresExplicitBooleanInViewCreationOptions() {
        assertEquals(
            TeachingViewOptions("sample", true),
            TeachingViewOptions.from(mapOf("studentId" to "sample", "assisted" to true)),
        )
        assertEquals(
            TeachingViewOptions("sample", false),
            TeachingViewOptions.from(mapOf("studentId" to "sample", "assisted" to false)),
        )
        for (args in listOf(
            null, "legacy", mapOf("assisted" to true), mapOf("studentId" to "sample"),
            mapOf("studentId" to "sample", "assisted" to "true"),
            mapOf("studentId" to 42, "assisted" to true),
        )) assertFalse(TeachingViewOptions.from(args).assisted)
    }

    @Test
    fun surveyLookupOnlyOnTheStudentHomePage() {
        val start = "https://$host/wx/ver4.5.0/index.html?v=4.9.0#"
        val home = listOf("", "home", "homepage", "main").joinToString("/")
        assertTrue(EvaluationOrigin.surveyHome(start + home))
        assertTrue(EvaluationOrigin.surveyHome(start + home + "?tab=1"))
        assertTrue(EvaluationOrigin.surveyHome(start + home + "/?tab=1"))
        assertTrue(EvaluationOrigin.loginRoute(start + "/user/login?redirect=$home"))
        assertFalse(EvaluationOrigin.loginRoute(start + home + "?redirect=/user/login"))
        assertFalse(EvaluationOrigin.loginRoute(start + "/user/login-extra"))
        for (path in listOf(
            "$home-other", home.replace("main","teacher-main"),
            "/user/login?redirect=$home", "/my-task/main/UnFinished",
            "/my-task-score-level/a/b/c/d", "/my-task/details/status=1",
        )) assertFalse(EvaluationOrigin.surveyHome(start + path))
        assertFalse(EvaluationOrigin.surveyHome("https://example.invalid/wx/index.html#$home"))
    }

    @Test
    fun progressOnlyReportsIncreasingVerifiedCountsWithKnownTaskSize() {
        val tracker = TeachingProgress("grades", 3)
        assertEquals(mapOf("kind" to "grades", "count" to 1, "total" to 3), tracker.accept(1, 3))
        for (badCount in listOf(null, -1, 0, 1, 4, 2.0, "2", true)) {
            assertEquals(null, tracker.accept(badCount, 3))
        }
        for (badTotal in listOf(null, 0, 2, 4, "3")) assertEquals(null, tracker.accept(2, badTotal))
        assertEquals(1, tracker.count)
        assertEquals(mapOf("kind" to "grades", "count" to 3, "total" to 3), tracker.accept(3, 3))
        assertEquals(null, tracker.accept(2, 3))
        assertEquals(null, TeachingProgress("other", 3).accept(1, 3))
        assertEquals(null, TeachingProgress("rubric", 1000).accept(1000, 1000))
        assertEquals(12, TeachingProgress("rubric", 14).accept(12, 14)?.get("count"))
    }

    @Test
    fun autofillRequiresExactHttpsDocument() {
        val url = "https://$host/wx/ver4.5.0/index.html"
        assertTrue(EvaluationOrigin.loginDocument("$url?v=4.9.0#/login"))
        assertTrue(EvaluationOrigin.loginDocument("https://$host/wx/index.html#/user/login"))
        assertTrue(EvaluationOrigin.loginDocument("https://$host/wx/ver4.9.1/index.html#/user/login"))
        assertFalse(EvaluationOrigin.loginDocument("https://$host/wx/thirdparty/index.html"))
        for (other in listOf(
            null, "$url.bak", "https://$host/wx/other.html", "https://$host/login",
            url.replace("https:", "http:"), url.replace(host, "$host.invalid"),
            url.replace("/wx/", "/wx/other/../"), url.replace(host, "$host:444"),
        )) assertFalse(EvaluationOrigin.loginDocument(other))
    }

    @Test
    fun separatesGradeDraftFromAnswerAndNeverTreatsRedirectParameterAsRoute() {
        val url = "https://$host/wx/ver4.5.0/index.html?v=4.9.0#"
        assertEquals("login", EvaluationOrigin.stage(url + "/user/login?redirect=/my-task-score-level/a/b/c/d"))
        assertEquals("home", EvaluationOrigin.stage(url + listOf("", "home", "homepage", "main", "?redirect=/user/login").joinToString("/")))
        assertEquals("other", EvaluationOrigin.stage(url + "/user/login-extra"))
        assertEquals("other", EvaluationOrigin.stage(url + "/my-task-score-level/"))
        assertEquals("grades", EvaluationOrigin.stage(url + "/my-task-score-level/a/b/c/d"))
        assertEquals("rubric", EvaluationOrigin.stage(url + "/my-task/answer-final-evaluate?example=1"))
        assertEquals("rubric", EvaluationOrigin.stage(url + "/my-task/details/status=1"))
        assertEquals("other", EvaluationOrigin.stage(url + "/my-task/main/1"))
        assertEquals("other", EvaluationOrigin.stage("https://example.invalid/wx/index.html#/my-task/details/1"))
    }

    @Test
    fun onlyReturnFromAnAnswerToTheSameDocumentsTaskList() {
        val start = "https://$host/wx/ver4.5.0/index.html?v=4.9.0#"
        val answer = start + "/my-task/answer-final-evaluate?course=one"
        val list = start + "/my-task/details/sample"
        assertTrue(EvaluationOrigin.canReturnToList(answer,list))
        assertEquals("list", EvaluationOrigin.rubricTransition(answer, list))
        assertEquals("answer", EvaluationOrigin.rubricTransition(list, answer))
        assertEquals("other", EvaluationOrigin.rubricTransition(answer, answer + "&tab=1"))
        assertEquals("other", EvaluationOrigin.rubricTransition(list, list + "?tab=1"))
        assertEquals("other", EvaluationOrigin.rubricTransition(answer, list.replace(host,"example.invalid")))
        assertEquals(null, EvaluationOrigin.rubricTransition(answer,answer))
        for (previous in listOf(null, answer, start + "/user/login", list.replace(host, "example.invalid"),
            list.replace("ver4.5.0", "ver4.9.0"), start + "/other?next=/my-task/details/sample")) {
            assertFalse(EvaluationOrigin.canReturnToList(answer,previous))
        }
        assertFalse(EvaluationOrigin.canReturnToList(list,list))
    }

    @Test
    fun mixedCaseAnswerAndEncodedNextCourseAreNotUnknownPages() {
        val app = "https://$host/wx/ver4.5.0/index.html?v=4.9.0#"
        val course = app + "/my-task/answer-Final-evaluate?semester=demo&TaskId=sample"
        val list = app + "/my-task/details/status"
        val redirect = app + "/middle-page/%2Fmy-task%2Fanswer-Final-evaluate%3Fsemester%3Ddemo"
        assertEquals("rubric", EvaluationOrigin.stage(course))
        assertEquals("answer", EvaluationOrigin.rubricTransition(list, course))
        assertEquals("list", EvaluationOrigin.rubricTransition(course, list))
        assertEquals("/my-task/answer-Final-evaluate", EvaluationOrigin.displayRoute(course))
        assertEquals("rubric", EvaluationOrigin.stage(redirect))
        assertTrue(EvaluationOrigin.redirecting(redirect))
        assertFalse(EvaluationOrigin.redirecting(course))
        assertEquals("other", EvaluationOrigin.stage(redirect.replace("Final", "other")))
        assertEquals("other", EvaluationOrigin.stage(course.replace("evaluate", "evaluate-other")))
    }

    @Test
    fun courseProgressAndCompletionRequireDistinctEvidence() {
        for (status in listOf("wait", "advanced", "all_done", "course_done", "stay")) {
            assertEquals(status, TeachingOutcome.rubric(false, true, null, status))
            assertEquals("page", TeachingOutcome.rubric(true, true, null, status))
        }
        for (status in listOf("submitted_current", "next", "reason_pending")) {
            assertEquals(status, TeachingOutcome.rubric(true, true, null, status))
            assertEquals("page", TeachingOutcome.rubric(false, true, null, status))
        }
        for (stage in listOf("login", "home", "grades", "other", null)) {
            assertEquals("page", TeachingOutcome.rubric(false, false, stage, "all_done"))
            assertEquals("page", TeachingOutcome.rubric(true, false, stage, "next"))
        }
        assertEquals("page", TeachingOutcome.rubric(true, true, null, "done"))
        assertEquals("returned", TeachingOutcome.rubric(true, false, "list", "page"))
        assertEquals("advanced", TeachingOutcome.rubric(false, false, "answer", "page"))
        assertEquals("page", TeachingOutcome.rubric(true, false, "answer", "page"))
        assertEquals("blocked", TeachingOutcome.rubric(true, false, "list", "interrupted"))
        assertEquals("blocked", TeachingOutcome.rubric(true, false, "list", "blocked"))
        assertEquals("blocked", TeachingOutcome.rubric(false, true, null, "interrupted"))
    }

    @Test
    fun evaluationProfileIsStablePerStudentWithoutEmbeddingId() {
        val first = TeachingEvaluationProfile.name("student-alpha")
        assertTrue(first.startsWith("teaching-"))
        assertTrue(first.length > "teaching-".length + 32)
        assertTrue(!first.contains("student-alpha"))
        assertTrue(first == TeachingEvaluationProfile.name(" student-alpha "))
        assertFalse(first == TeachingEvaluationProfile.name("student-beta"))
        assertTrue(TeachingEvaluationProfile.name("").startsWith("teaching-anonymous-"))
        assertFalse(TeachingEvaluationProfile.name("") == TeachingEvaluationProfile.name(""))
    }

    @Test
    fun clearOnlyOurProfilesIncludingLegacySessionsAndReportPartialFailure() {
        val owned = listOf(
            TeachingEvaluationProfile.name("student-alpha"),
            TeachingEvaluationProfile.name("student-beta"),
            TeachingEvaluationProfile.name(""),
            "teaching-29b45078-4720-4a15-b5c3-fdd08f581c5a",
        )
        val other = listOf("Default", "campus-map", "teaching-other", "other-" + owned.first())
        val attempted = mutableListOf<String>()
        assertFalse(TeachingEvaluationProfile.clearMatching(owned + other) {
            attempted += it
            if (it == owned.first()) error("profile busy")
            true
        })
        assertEquals(owned, attempted)
        assertFalse(TeachingEvaluationProfile.clearMatching(owned) { false })
        assertTrue(TeachingEvaluationProfile.clearMatching(other) { error("unexpected deletion") })
        assertTrue(TeachingEvaluationProfile.clearMatching(owned) { true })
    }

    @Test
    fun rosterRequiresOfficialHttpsApp() {
        assertTrue(EvaluationOrigin.allows("https://$host/wx/ver4.5.0/index.html?v=4.9.0#/survey", true))
        assertTrue(EvaluationOrigin.allows("https://$host:443/wx/index.html#/survey", true))
        assertTrue(EvaluationOrigin.allows("https://$host/login"))
        assertFalse(EvaluationOrigin.allows("https://$host/login", true))
        assertFalse(EvaluationOrigin.allows("https://$host/wx/../other", true))
        assertFalse(EvaluationOrigin.allows("https://$host/wx-test/", true))
    }

    @Test
    fun rejectsOtherOriginsSchemesAndUserInfo() {
        for (url in listOf(
            null, "", "about:blank", "file:///wx/index.html", "javascript:void(0)",
            "http://$host/wx/", "https://$host:444/wx/", "https://$host.invalid/wx/",
            "https://$host@example.org/wx/", "https://user@$host/wx/", "https://$host\\@example.org/wx/",
            "https://$host%2f.example.org/wx/", "https://example.org/wx/?next=https://$host/wx/",
        )) assertFalse(EvaluationOrigin.allows(url))
    }
}
