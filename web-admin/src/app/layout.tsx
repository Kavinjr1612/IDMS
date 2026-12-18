import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "IDMS — Integrated Distributor Management System",
  description: "Multi-brand FMCG Distributor Management System (GST Billing, FEFO Inventory, Credit & Field Sync)",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <head>
        <link
          href="https://fonts.googleapis.com/css2?family=Mulish:wght@600;700&display=swap"
          rel="stylesheet"
        />
        <link
          href="https://fonts.googleapis.com/css2?family=Instrument+Sans:wght@400;500;600&display=swap"
          rel="stylesheet"
        />
        <link
          href="https://fonts.googleapis.com/css2?family=Source+Code+Pro:wght@500&display=swap"
          rel="stylesheet"
        />
        <link
          href="https://fonts.googleapis.com/css2?family=Material+Symbols+Outlined:wght,FILL@100..700,0..1&display=block"
          rel="stylesheet"
        />
      </head>
      <body className="bg-surface-canvas text-on-surface font-body antialiased">
        {children}
      </body>
    </html>
  );
}
