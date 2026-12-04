// S3 reader compilation/integration fixture; not a deployable pilot ingress.
// Polling is disabled. A one-object prefix listing can repeatedly select an
// already-admitted retained object; repeat-use admission needs a separate proof.
// Uses the existing S3 connector and preserves native admission identities.
module org.pipelineframework.csv
app "csv-payments" via rest on function

java org.pipelineframework.csv.service
  bind ProcessCsvPaymentsInputService
  bind ProcessApprovedPaymentStatusService
  bind ProcessUnapprovedPaymentStatusService
  bind ProcessFinalizePaymentOutputService

java org.pipelineframework.csv.common.mapper
  bind CsvPaymentFileObjectMapper
  bind CsvPaymentOutputPublishMapper
  bind CsvPaymentsInputFileGrpcMapper
  bind PaymentOutputGrpcMapper
  bind PaymentRecordRepresentationMapper
  bind PaymentOutputPersistenceMapper

connector csv-input-s3  = s3.objects@1
connector csv-output-s3 = s3.objects@1

source csv-payment-files = object.s3 (
  binding  = "csv-input-s3",
  bucket   = "csv-payments-input",
  prefix   = "incoming/",
  include  = ["incoming/*.csv"],
  poll     = (enabled = false, interval = 10s, batchSize = 1),
  identity = (fields = [provider, container, key, etag]),
  payload  = (mode = reference, maxBytes = 1048576)
)

publish csv-upload-files = object.s3 (
  binding     = "csv-input-s3",
  bucket      = "csv-payments-input",
  prefix      = "incoming/",
  keyTemplate = "{groupKey}.csv",
  contentType = "text/csv",
  grouping    = (maxOpenGroups = 1)
)

publish csv-payment-output-files = object.s3 (
  binding     = "csv-output-s3",
  bucket      = "csv-payments-output",
  prefix      = "processed/",
  keyTemplate = "{groupKey}.out",
  contentType = "text/csv",
  grouping    = (maxOpenGroups = 1)
)

// Restricted FUNCTION upload shape; live AWS and Cloud deployment acceptance are separate gates.
payload csv-input-upload = upload csv-upload-files (
  canonicalType      = CsvPaymentsInputFile,
  referenceField     = contentRef,
  contentTypes       = ["text/csv"],
  maxBytes           = 1048576,
  authorizationScope = "csv.upload"
)

// First burn: S3 results and native Durable state; SQL history is not enabled.
java org.pipelineframework.csv.domain
  record CsvPaymentsInputFile
    filepath:       path
    csvFolderPath:  path
    sourceIdentity: string
    contentRef?:    payload_ref

  record PaymentRecord
    id:                       uuid
    csvId:                    string
    recipient:                string
    amount:                   decimal
    currency:                 currency
    csvPaymentsInputFilePath: path
    mapping persistence to org.pipelineframework.csv.common.domain.PaymentRecord via PaymentRecordRepresentationMapper
    mapping opencsv     to org.pipelineframework.csv.common.domain.PaymentRecord via PaymentRecordRepresentationMapper

  record ApprovedPaymentStatus
    reference:       string
    status:          string
    message:         string
    fee:             decimal
    conversationId:  uuid
    statusCode:      int64
    paymentRecordId: uuid
    paymentRecord:   PaymentRecord

  record UnapprovedPaymentStatus
    reference:       string
    status:          string
    message:         string
    fee:             decimal
    conversationId:  uuid
    statusCode:      int64
    paymentRecordId: uuid
    paymentRecord:   PaymentRecord

  record ApprovedPaymentOutput
    csvPaymentsOutputFilename: string
    csvPaymentsInputFilePath:  path
    csvId:                     string
    recipient:                 string
    amount:                    decimal
    currency:                  currency
    conversationId:            uuid
    status:                    int64
    message:                   string
    fee:                       decimal

  record UnapprovedPaymentOutput
    csvPaymentsOutputFilename: string
    csvPaymentsInputFilePath:  path
    csvId:                     string
    recipient:                 string
    amount:                    decimal
    currency:                  currency
    conversationId:            uuid
    status:                    int64
    message:                   string
    fee:                       decimal

  record PaymentOutput
    csvPaymentsOutputFilename: string
    csvPaymentsInputFilePath:  path
    csvId:                     string
    recipient:                 string
    amount:                    decimal
    currency:                  currency
    conversationId:            uuid
    status:                    int64
    message:                   string
    fee:                       decimal
    mapping persistence to org.pipelineframework.csv.common.domain.PaymentOutput via PaymentOutputPersistenceMapper

  union PaymentStatus
    approved:   ApprovedPaymentStatus
    unapproved: UnapprovedPaymentStatus

  union PaymentOutputBranch
    approved:   ApprovedPaymentOutput
    unapproved: UnapprovedPaymentOutput

pipeline of PaymentOutput*: main
  from csv-payment-files via CsvPaymentFileObjectMapper
  process CsvPaymentsInputFile using ProcessCsvPaymentsInputService via CsvPaymentsInputFileGrpcMapper (paging = (maxRecords = 1000))
    as "Process Csv Payments Input"
    await (
      operationOutput = (type = PaymentRecord, java = org.pipelineframework.csv.common.domain.PaymentRecord),
      timeout         = 5m,
      idempotency     = [csvPaymentsInputFilePath, csvId, recipient, amount, currency],
      correlation     = signedResumeToken,
      transport       = sqs (
        request  = (queueUrl = "http://localstack:4566/000000000000/csv-payment-await-requests"),
        response = (queueUrl = "http://localstack:4566/000000000000/csv-payment-await-results")
      )
    )
  match PaymentStatus* to PaymentOutputBranch*
    approved of ApprovedPaymentOutput:
      process ApprovedPaymentStatus
        as "Process Approved Payment Status"
    unapproved of UnapprovedPaymentOutput:
      process UnapprovedPaymentStatus
        as "Process Unapproved Payment Status"
  finalize PaymentOutputBranch* using ProcessFinalizePaymentOutputService (outboundMapper = PaymentOutputGrpcMapper)
    as "Finalize Payment Output"
    terminal
  to csv-payment-output-files via CsvPaymentOutputPublishMapper
