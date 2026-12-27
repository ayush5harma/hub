import Foundation

/// A file as its reader understood it.
public enum ImportedDocument: Equatable, Sendable {
    case payrollStatement(PayrollTaxStatement)
    case payslip(Payslip)
    case annualInformationStatement(AnnualInformationStatement)
    case bankStatement(BankStatementSummary)
    case growwGains(GrowwCapitalGains)
    case indmoneyTaxReport(INDmoneyTaxReport)

    /// The tax year the file belongs to when that is not `year`; nil when it has something to say about it. A
    /// bank statement may run across years, since its rows are dated; every other file must be wholly of one.
    func otherTaxYear(than year: String) -> String? {
        guard let start = TaxYearSpan.start(year), let end = TaxYearSpan.end(year) else { return nil }
        /// The year of a period that must lie inside the one asked for.
        func outside(from: String, to: String) -> String? {
            if from < start { return TaxYearSpan.year(of: from) }
            return to > end ? TaxYearSpan.year(of: to) : nil
        }
        switch self {
        case .payrollStatement(let statement): return statement.taxYear == year ? nil : statement.taxYear
        case .annualInformationStatement(let statement): return statement.taxYear == year ? nil : statement.taxYear
        case .indmoneyTaxReport(let report): return report.taxYear == year ? nil : report.taxYear
        case .payslip(let payslip): return outside(from: payslip.month + "-01", to: payslip.month + "-01")
        case .growwGains(let gains): return outside(from: gains.periodFrom, to: gains.periodTo)
        case .bankStatement(let statement):
            if statement.periodTo < start { return TaxYearSpan.year(of: statement.periodTo) }
            return statement.periodFrom > end ? TaxYearSpan.year(of: statement.periodFrom) : nil
        }
    }
}

/// Why a file was not read, in the owner's words. No case carries an amount or a name.
public enum DocumentIntakeError: Error, Equatable, LocalizedError {
    case notRecognised
    case wrongPassword
    case passwordNeeded
    case wrongTaxYear(expected: String, found: String)
    /// The reader's own refusal, as it words it.
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .notRecognised:
            "Hub does not recognise this file. It reads payslips, payroll tax statements, the Annual Information "
                + "Statement, statements from SBI, IDFC FIRST and IndusInd, and reports from Groww and INDmoney. "
                + "Nothing was saved."
        case .wrongPassword: "That password does not open this file."
        case .passwordNeeded: "This file is protected. Enter its password to read it."
        case .wrongTaxYear(let expected, let found):
            "This file is for tax year \(found), but Hub is working on \(expected). Nothing was saved."
        case .refused(let why): why
        }
    }
}

/// One entry point from a file's bytes to a read document. A file is told by what is in it: a file name says
/// nothing reliable.
public enum DocumentIntake {
    /// The app extracts a PDF's text with PDFKit, opening it with its password first, and passes the pages.
    public static func read(pdfPages: [String], expectingYear: String?) throws -> ImportedDocument {
        guard let kind = TaxDocumentDetector.kind(ofPDFText: pdfPages) else { throw DocumentIntakeError.notRecognised }
        let document: ImportedDocument
        do {
            document = switch kind {
            case .payrollStatement:
                .payrollStatement(try PayrollTaxStatementReader.read(pages: pdfPages, expecting: expectingYear))
            case .payslip: .payslip(try PayslipReader.read(pages: pdfPages))
            case .annualInformationStatement:
                .annualInformationStatement(try AnnualInformationStatementReader.read(pages: pdfPages, expecting: expectingYear))
            }
        } catch TaxDocumentError.wrongTaxYear(let expected, let found) {
            throw DocumentIntakeError.wrongTaxYear(expected: expected, found: found)
        } catch let error as TaxDocumentError {
            throw DocumentIntakeError.refused(error.localizedDescription)
        }
        return try checked(document, expectingYear)
    }

    public static func needsPassword(workbook: Data) -> Bool { XLSXReader.isEncrypted(workbook) }

    public static func read(workbook: Data, password: String?, expectingYear: String?) throws -> ImportedDocument {
        do {
            var data = workbook
            if needsPassword(workbook: data) {
                guard let password, !password.isEmpty else { throw DocumentIntakeError.passwordNeeded }
                data = try OfficeCrypto.decrypt(data, password: password)
            }
            let sheets = try XLSXReader.sheets(data)
            let names = Set(sheets.map { SheetText.key(.text($0.name)) })
            let document: ImportedDocument
            if BankStatementReader.recognise(sheets) != nil {
                document = .bankStatement(try BankStatementReader.read(data))
            } else if BrokerReports.growwSheet(sheets) != nil {
                document = .growwGains(try BrokerReports.growwCapitalGains(data))
            } else if names.contains("ltcg") || names.contains("stcg") {
                document = .indmoneyTaxReport(try BrokerReports.indmoneyTaxReport(data))
            } else {
                throw DocumentIntakeError.notRecognised
            }
            return try checked(document, expectingYear)
        } catch let error as DocumentIntakeError {
            throw error
        } catch OfficeCryptoError.wrongPassword {
            throw DocumentIntakeError.wrongPassword
        } catch XLSXError.notAWorkbook {
            throw DocumentIntakeError.notRecognised
        } catch {
            throw DocumentIntakeError.refused(error.localizedDescription)
        }
    }

    private static func checked(_ document: ImportedDocument, _ year: String?) throws -> ImportedDocument {
        if let year, let found = document.otherTaxYear(than: year) {
            throw DocumentIntakeError.wrongTaxYear(expected: year, found: found)
        }
        return document
    }
}
