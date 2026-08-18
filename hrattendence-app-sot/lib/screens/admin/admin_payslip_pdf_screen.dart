import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../theme/app_theme.dart';

/// Displays a payslip PDF served from a network URL (e.g. the pdfUrl
/// returned by POST /api/salary/generate) using Syncfusion's PDF viewer.
class AdminPayslipPdfScreen extends StatefulWidget {
  final String pdfUrl;
  final String employeeName;
  final String month;

  const AdminPayslipPdfScreen({
    super.key,
    required this.pdfUrl,
    required this.employeeName,
    required this.month,
  });

  @override
  State<AdminPayslipPdfScreen> createState() => _AdminPayslipPdfScreenState();
}

class _AdminPayslipPdfScreenState extends State<AdminPayslipPdfScreen> {
  String? _errorMessage;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppColors.textDark),
        title: Text(
          '${widget.employeeName} • ${widget.month}',
          style: GoogleFonts.poppins(
              fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textDark),
        ),
        actions: [
          IconButton(
            tooltip: 'Download',
            icon: const Icon(Icons.download_outlined, color: AppColors.primary),
            onPressed: () async {
              final ok = await launchUrl(Uri.parse(widget.pdfUrl), mode: LaunchMode.externalApplication);
              if (!ok && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Could not open download link',
                      style: GoogleFonts.poppins(color: Colors.white)),
                  backgroundColor: AppColors.error,
                  behavior: SnackBarBehavior.floating,
                ));
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: _errorMessage != null
            ? Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.picture_as_pdf_outlined,
                    size: 48, color: AppColors.error),
                const SizedBox(height: 12),
                Text(
                  'Could not open payslip',
                  style: GoogleFonts.poppins(
                      fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textDark),
                ),
                const SizedBox(height: 6),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textLight),
                ),
              ],
            ),
          ),
        )
            : SfPdfViewer.network(
          widget.pdfUrl,
          canShowScrollHead: true,
          canShowScrollStatus: true,
          pageLayoutMode: PdfPageLayoutMode.continuous,
          onDocumentLoadFailed: (details) {
            setState(() {
              _errorMessage = '${details.error} - ${details.description}';
            });
          },
        ),
      ),
    );
  }
}