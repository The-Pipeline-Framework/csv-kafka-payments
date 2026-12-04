package org.pipelineframework.csv.orchestrator.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.io.StringReader;
import java.net.URISyntaxException;
import java.net.URL;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Properties;
import java.util.regex.Pattern;

import org.junit.jupiter.api.Test;

class CsvPaymentsAwaitPersistenceScopeTest {

    @Test
    void persistenceAspectTargetsConcreteServiceSteps() throws IOException {
        String pipelineTpl = Files.readString(resolveConfigPath("pipeline.tpl"));
        assertFalse(pipelineTpl.contains("record CsvFolder"),
                "Default object-ingest pipeline must not retain the removed folder-admission type");

        assertTrue(
                pipelineTpl.contains("plugin persistence = org.pipelineframework.plugin.persistence.PersistenceService"),
                "Expected persistence plugin in pipeline.tpl");
        assertFalse(
                pipelineTpl.contains("ProcessFolderService"),
                "Default persistence should not target the legacy folder ingestion step");
        assertTrue(
                pipelineTpl.contains("and persistence (paging = (maxRecords = 1000))\n    as \"Process Csv Payments Input\""),
                "Persistence should include the CSV parsing step");
        assertTrue(
                pipelineTpl.contains("and persistence\n    as \"Finalize Payment Output\""),
                "Persistence should include the finalize payment output step");
        assertTrue(
                pipelineTpl.contains("as \"Process Approved Payment Status\""),
                "Pipeline should declare the approved branch processing step");
        assertTrue(
                pipelineTpl.contains("as \"Process Unapproved Payment Status\""),
                "Pipeline should declare the unapproved branch processing step");
        assertFalse(
                pipelineTpl.contains("process ApprovedPaymentStatus and persistence"),
                "Persistence should not target the approved branch projection step");
        assertFalse(
                pipelineTpl.contains("process UnapprovedPaymentStatus and persistence"),
                "Persistence should not target the unapproved branch projection step");
        assertFalse(
                pipelineTpl.contains("ProcessCsvPaymentsOutputFileService"),
                "Default persistence should not target the legacy output-file step");
        assertTrue(
                Pattern.compile("(?m)^\\s*from\\s+csv-payment-files\\b")
                        .matcher(pipelineTpl)
                        .find(),
                "Default pipeline should use object ingest");
        assertTrue(
                Pattern.compile("(?m)^\\s*to\\s+csv-payment-output-files\\b")
                        .matcher(pipelineTpl)
                        .find(),
                "Default pipeline should use object publish");
        assertFalse(
                pipelineTpl.contains("kind: await"),
                "Default pipeline must not retain the removed standalone Await syntax");
    }

    @Test
    void csvRuntimeLayoutsDoNotRelyOnDuplicateKeyUpsert() throws IOException {
        List<String> configFiles = List.of(
                "persistence-svc/src/main/resources/application.properties",
                "pipeline-runtime-svc/src/main/resources/application.properties",
                "monolith-svc/src/main/resources/application.properties");

        for (String relativePath : configFiles) {
            String config = Files.readString(resolveExamplePath(relativePath));
            assertTrue(
                    config.contains("persistence.duplicate-key=ignore"),
                    () -> relativePath + " should ignore duplicate idempotent persistence side effects");
        }
    }

    @Test
    void awaitRequestTopicMatchesPaymentProviderRequestTopic() throws IOException {
        Properties orchestratorConfig = loadExampleProperties("orchestrator-svc/src/main/resources/application.properties");
        Properties providerConfig = loadExampleProperties("payments-processing-svc/src/main/resources/application.properties");
        Properties monolithConfig = loadExampleProperties("monolith-svc/src/main/resources/application.properties");

        String providerRequestTopic = providerConfig.getProperty("mp.messaging.incoming.csv-payment-provider-requests.topic");
        assertEquals(
                providerRequestTopic,
                orchestratorConfig.getProperty("mp.messaging.outgoing.tpf-await-kafka-requests.topic"),
                "Modular orchestrator await requests must be published to the provider request topic");
        assertEquals(
                monolithConfig.getProperty("mp.messaging.incoming.csv-payment-provider-requests.topic"),
                monolithConfig.getProperty("mp.messaging.outgoing.tpf-await-kafka-requests.topic"),
                "Monolith await requests must be published to the in-process provider request topic");
    }

    private static Path resolveConfigPath(String fileName) {
        URL resource = Thread.currentThread().getContextClassLoader().getResource("config/" + fileName);
        if (resource != null) {
            try {
                return Path.of(resource.toURI()).normalize();
            } catch (URISyntaxException e) {
                throw new IllegalStateException("Invalid config resource URI: " + resource, e);
            }
        }

        Path userDir = Path.of(System.getProperty("user.dir", ".")).normalize();
        Path direct = userDir.resolve("config").resolve(fileName).normalize();
        if (Files.exists(direct)) {
            return direct;
        }

        Path parent = userDir.resolve("..").resolve("config").resolve(fileName).normalize();
        if (Files.exists(parent)) {
            return parent;
        }

        throw new IllegalStateException("Could not resolve config/" + fileName);
    }

    private static Path resolveExamplePath(String relativePath) {
        Path userDir = Path.of(System.getProperty("user.dir", ".")).normalize();
        Path direct = userDir.resolve(relativePath).normalize();
        if (Files.exists(direct)) {
            return direct;
        }

        Path parent = userDir.resolve("..").resolve(relativePath).normalize();
        if (Files.exists(parent)) {
            return parent;
        }

        throw new IllegalStateException("Could not resolve " + relativePath);
    }

    private static Properties loadExampleProperties(String relativePath) throws IOException {
        Properties properties = new Properties();
        properties.load(new StringReader(Files.readString(resolveExamplePath(relativePath))));
        return properties;
    }
}
