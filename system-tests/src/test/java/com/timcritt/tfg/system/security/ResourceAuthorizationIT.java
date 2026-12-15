package com.timcritt.tfg.system.security;

import com.timcritt.tfg.system.support.AuthenticationClient;
import com.timcritt.tfg.system.support.AuthenticationClient.Account;
import com.timcritt.tfg.system.support.TestConfig;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.EnumMap;
import java.util.Map;
import java.util.stream.Stream;

import static io.restassured.RestAssured.given;
import static org.junit.jupiter.api.Assertions.*;

class ResourceAuthorizationIT {

    private static final String MATERIAL_API =
            "/materials/api/toefl-speaking";

    private static final String STORAGE_API =
            "/materials/api/storage/presigned-url";

    private static final String BUCKET = "toefl";

    private static final Map<Account, String> tokens =
            new EnumMap<>(Account.class);

    private record MaterialFixture(
            long materialId,
            long nodeId,
            String storageKey
    ) {}

    private static final MaterialFixture STUDENT_ASSIGNED =
            new MaterialFixture(
                    5L, 46L,
                    "speaking/5/part1/audio/question_1/"
                    + "bbe178d2-0151-49b1-96e1-80ecef7afd85.mp3"
            );

    private static final MaterialFixture TEACHER_ASSIGNED =
            new MaterialFixture(
                    13L, 158L,
                    "speaking/13/part1/audio/question_1.mp3"
            );

    private static final MaterialFixture OTHER_CLASSROOM =
            new MaterialFixture(
                    6L, 60L,
                    "speaking/6/part1/audio/question_1/"
                    + "2f5fadee-8827-4d65-807f-e341c9fc9d1f.mp3"
            );

    private static final MaterialFixture UNASSIGNED =
            new MaterialFixture(
                    2L, 4L,
                    "speaking/2/part1/audio/question_1/"
                    + "24df7a42-402e-4c3b-95d0-46848fcda8cc.mp3"
            );

    @BeforeAll
    static void authenticateAccounts() {
        for (Account account : Account.values()) {
            tokens.put(account, AuthenticationClient.login(account));
        }
    }

    static Stream<Arguments> accessScenarios() {
        return Stream.of(
                Arguments.of(
                        "Student permitted assignment",
                        Account.STUDENT, STUDENT_ASSIGNED, 200),

                Arguments.of(
                        "Student excluded by assignment role",
                        Account.STUDENT, TEACHER_ASSIGNED, 403),

                Arguments.of(
                        "Student outside classroom",
                        Account.STUDENT, OTHER_CLASSROOM, 403),

                Arguments.of(
                        "Student unassigned material",
                        Account.STUDENT, UNASSIGNED, 403),

                Arguments.of(
                        "Teacher reads student-assigned material",
                        Account.TEACHER, STUDENT_ASSIGNED, 200),

                Arguments.of(
                        "Teacher reads teacher-assigned material",
                        Account.TEACHER, TEACHER_ASSIGNED, 200),

                Arguments.of(
                        "Platform teacher acting as classroom student",
                        Account.TEACHER, OTHER_CLASSROOM, 200),

                Arguments.of(
                        "Administrator previews unassigned material",
                        Account.ADMIN, UNASSIGNED, 200),

                Arguments.of(
                        "Unauthenticated request",
                        null, STUDENT_ASSIGNED, 401)
        );
    }

    private io.restassured.specification.RequestSpecification
    request(Account account) {

        var request = given().spec(TestConfig.request());

        if (account != null) {
            request.auth().oauth2(tokens.get(account));
        }

        return request;
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("accessScenarios")
    void questionAccess(
            String scenario,
            Account account,
            MaterialFixture material,
            int expectedStatus
    ) {
        request(account)
                .when()
                .get(MATERIAL_API
                        + "/material/{materialId}/part/1/question/1",
                        material.materialId())
                .then()
                .statusCode(expectedStatus);
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("accessScenarios")
    void nodeAssetsAccess(
            String scenario,
            Account account,
            MaterialFixture material,
            int expectedStatus
    ) {
        request(account)
                .when()
                .get(MATERIAL_API + "/material-nodes/{nodeId}/assets",
                        material.nodeId())
                .then()
                .statusCode(expectedStatus);
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("accessScenarios")
    void presignedUrlAccess(
            String scenario,
            Account account,
            MaterialFixture material,
            int expectedStatus
    ) {
        request(account)
                .queryParam("bucket", BUCKET)
                .queryParam("objectKey", material.storageKey())
                .when()
                .get(STORAGE_API)
                .then()
                .statusCode(expectedStatus);
    }

    @Test
    void unknownStorageKeyIsDeniedEvenForAdministrator() {
        request(Account.ADMIN)
                .queryParam("bucket", BUCKET)
                .queryParam("objectKey", "nonexistent-test-object.mp3")
                .when()
                .get(STORAGE_API)
                .then()
                .statusCode(403);
    }

    @Test
    void unknownNodeIsDeniedEvenForAdministrator() {
        request(Account.ADMIN)
                .when()
                .get(MATERIAL_API + "/material-nodes/{nodeId}/assets",
                        Long.MAX_VALUE)
                .then()
                .statusCode(403);
    }

    @Test
    void arbitraryStorageBucketIsDenied() {
        request(Account.ADMIN)
                .queryParam("bucket", "unauthorised-test-bucket")
                .queryParam("objectKey", STUDENT_ASSIGNED.storageKey())
                .when()
                .get(STORAGE_API)
                .then()
                .statusCode(403);
    }

    @Test
    void invalidJwtCannotObtainPresignedUrl() {
        given()
                .spec(TestConfig.request())
                .auth().oauth2("invalid-token")
                .queryParam("bucket", BUCKET)
                .queryParam("objectKey", STUDENT_ASSIGNED.storageKey())
                .when()
                .get(STORAGE_API)
                .then()
                .statusCode(401);
    }

    @Test
    void authorisedPresignedUrlPermitsActualAudioDownload()
            throws Exception {

        String signedUrl = request(Account.STUDENT)
                .queryParam("bucket", BUCKET)
                .queryParam("objectKey", STUDENT_ASSIGNED.storageKey())
                .when()
                .get(STORAGE_API)
                .then()
                .statusCode(200)
                .extract()
                .asString()
                .trim();

        assertFalse(signedUrl.isBlank());

        HttpClient client = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(5))
                .build();

        HttpRequest downloadRequest = HttpRequest.newBuilder()
                .uri(URI.create(signedUrl))
                .timeout(Duration.ofSeconds(15))
                .GET()
                .build();

        HttpResponse<byte[]> response = client.send(
                downloadRequest,
                HttpResponse.BodyHandlers.ofByteArray()
        );

        assertEquals(200, response.statusCode());
        assertTrue(response.body().length > 0);
    }
}
