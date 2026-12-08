# Casa Michela Application

Web and mobile platform for managing the activities of [Associazione Casa Michela](https://www.casamichela.it) (Thiene, Italy), a non-profit organization providing after-school tutoring, educational support, and psychological services to students of all ages.

* **Web**: [app.casamichela.it](https://app.casamichela.it)
* **Mobile**: Android and iOS apps, distributed through Google Play and the App Store

## OVERVIEW

The application supports the organizational and administrative activities of the association in a single system.

Before it, most operations were handled manually through informal tools such as messaging apps and spreadsheets, which led to inefficiencies, a higher risk of errors, and difficulties in managing and accessing data.

The application manages every aspect of the association in a structured way, from bookings and calendars to payments and accounting, improving coordination between families, teachers, and staff and reducing manual work.

## FEATURES

* **Bookings and availability**: families book lessons by subject and time band, teachers give their weekly availability, and opening hours and closures are managed by the association
* **Calendar**: automatic generation of the lesson calendar from bookings and availability, manual editing, room assignments, and publication of each time band to families and teachers
* **Payments**: annual membership fees, monthly, hourly, and package tariffs, yearly renewals, and online payments through Stripe
* **Accounting**: daily and monthly summaries for teachers and students, teacher compensation and receipts, statistics, and PDF exports
* **Communication**: notices with attachments, push notifications on web, Android, and iOS, reports to the administrators, and release notes inside the app
* **Educational support**: certifications (DSA, BES, ADHD), psychological support, and notes shared between psychologists, teachers, and administrators
* **People and access**: members, enrollments and re-enrollments, role-based access control, accounts created by the association, and session and device management
* **Personalization**: Italian and English, colour themes with a dark mode, and guided tours of each page

## PROJECT STATUS & ROADMAP

**Version 1.0** (December 2026)
* In production on the web, with the Android and iOS apps
* Bookings, availability, calendar generation and publication, payments, accounting, notifications, and educational support

**Next**
* Administrator and psychologist areas in the mobile apps (web only for now)
* Course booking for course participants

## USER ROLES

The system supports multiple user roles, and one person can hold several of them:

* **Parents** – book lessons for their children, follow their calendars, and pay fees and lessons online
* **Students** – view their lessons; adult students also book and pay for themselves
* **Teachers** – give their availability, receive their calls to lessons, write notes on lessons, and follow their hours and compensation
* **Psychologists** – record certifications and psychological support, and write methodological notes for teachers (web only)
* **Course Participants** – members attending the association's courses, reached by its notices
* **Administrators** – manage people, enrollments, calendars, payments, accounting, and communications (web only)

## ARCHITECTURE

The system follows a client-server architecture:

* **Frontend**: Flutter (Dart), one codebase for the web and the Android and iOS apps, with a dedicated mobile interface
* **Backend**: FastAPI (Python), SQLAlchemy, and Alembic migrations
* **Database**: PostgreSQL
* **API**: RESTful services
* **Scheduling**: Google OR-Tools (CP-SAT solver)
* **Payments**: Stripe Checkout
* **Notifications**: Web Push, Firebase Cloud Messaging, and Apple Push Notification service
* **Email**: Resend

The application is designed with a modular structure, including:

* Identity and Access Management
* Booking and Availability Management
* Scheduling and Calendar System
* Payments and Accounting
* Educational and Psychological Support
* Communication and Notification Service
* Document Generation (PDF)
* Logging and Audit System

## DEPLOYMENT

The system runs on AWS cloud infrastructure and is served at `app.casamichela.it`.
The backend and the database run in Docker containers behind nginx.
A separate demo environment, holding only fictitious data, is used by the app stores' reviewers.

## DOCUMENTATION

The project plan and presentation, in Italian, are in [Documentation (in Italian)](<Documentation (in Italian)>).

## LICENSE

This project is **source-available**.
The source code is publicly accessible for viewing purposes only. Reuse, modification, or redistribution is not permitted without explicit authorization from the author.
See the [LICENSE.md](LICENSE.md) file for full details.

## AUTHOR

**Nicolò Calore**

Developed for Associazione Casa Michela

