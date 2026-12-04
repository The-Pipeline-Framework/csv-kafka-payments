module org.pipelineframework.csv
app "csv-payments" via grpc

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

source csv-payment-files = object.filesystem (
  root     = "../input-csv-file-processing-svc/csv",
  prefix   = "",
  include  = ["*.csv"],
  poll     = (enabled = true, interval = 10s, batchSize = 50),
  identity = (fields = [provider, container, key, etag]),
  payload  = (mode = reference)
)

publish csv-payment-output-files = object.filesystem (
  root        = "../input-csv-file-processing-svc/csv",
  keyTemplate = "{groupKey}.out",
  contentType = "text/csv",
  grouping    = (maxOpenGroups = 1)
)

plugin persistence = org.pipelineframework.plugin.persistence.PersistenceService (
  enabledTargets = [GRPC_SERVICE, CLIENT_STEP, GRPC_SERVICE_SIDE_EFFECT_ONLY]
)

java org.pipelineframework.csv.domain
  record CsvPaymentsInputFile
    filepath:       path
    csvFolderPath:  path
    sourceIdentity: string
    contentRef?:    payload_ref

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

java org.pipelineframework.csv.domain
  record PaymentRecord
    id:                       uuid
    csvId:                    string
    recipient:                string
    amount:                   decimal
    currency:                 currency
    csvPaymentsInputFilePath: path
    mapping persistence to org.pipelineframework.csv.common.domain.PaymentRecord via PaymentRecordRepresentationMapper
    mapping opencsv     to org.pipelineframework.csv.common.domain.PaymentRecord via PaymentRecordRepresentationMapper

pipeline of PaymentOutput*: main
  from csv-payment-files via CsvPaymentFileObjectMapper
  process CsvPaymentsInputFile using ProcessCsvPaymentsInputService via CsvPaymentsInputFileGrpcMapper and persistence (paging = (maxRecords = 1000))
    as "Process Csv Payments Input"
    await PaymentRecord (
      timeout     = 5m,
      idempotency = [csvPaymentsInputFilePath, csvId, recipient, amount, currency],
      correlation = signedResumeToken,
      transport   = kafka (
        request  = (topic = "csv-payments.payment.requests", key = correlationId),
        response = (topic = "csv-payments.payment.results"),
        group    = "csv-payments-orchestrator"
      )
    )
  match PaymentStatus* to PaymentOutputBranch*
    approved of ApprovedPaymentOutput:
      process ApprovedPaymentStatus
        as "Process Approved Payment Status"
    unapproved of UnapprovedPaymentOutput:
      process UnapprovedPaymentStatus
        as "Process Unapproved Payment Status"
  finalize PaymentOutputBranch* using ProcessFinalizePaymentOutputService (outboundMapper = PaymentOutputGrpcMapper) and persistence
    as "Finalize Payment Output"
    terminal
  to csv-payment-output-files via CsvPaymentOutputPublishMapper
