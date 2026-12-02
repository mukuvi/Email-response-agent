# StarVoniq Client Inquiry Agent

An AI-powered client inquiry management and communication automation system built for **StarVoniq**.

The system is designed to automate the initial stages of client engagement by receiving inquiries, understanding client needs, maintaining conversation history, collecting project requirements, and notifying the team when human intervention is needed.

## Overview

Managing client inquiries manually can be time-consuming, especially when handling multiple potential projects across different communication channels.

The StarVoniq Client Inquiry Agent aims to simplify this process through AI-powered email handling and workflow automation.

Rather than functioning as a basic automated email responder, the agent is designed to maintain context across conversations, ask relevant follow-up questions, and progressively build a structured understanding of each client's project.

Its primary goal is to make client onboarding more organized, responsive, and efficient while keeping important business decisions under human control.

## Key Objectives

- Automate the initial handling of incoming client inquiries.
- Understand the services and solutions prospective clients are interested in.
- Ask relevant questions to clarify project requirements.
- Maintain conversation history and client information.
- Extract structured project details from natural-language conversations.
- Identify when a client requests or accepts a consultation call.
- Notify the team when human intervention is required.
- Reduce repetitive administrative communication.

## System Architecture

The project uses a workflow-based architecture, with each component responsible for a specific task.

| Component | Responsibility |
|---|---|
| n8n | Workflow orchestration and automation |
| Supabase | Persistent database for clients, conversations, messages, and project requirements |
| Groq | AI inference and natural-language processing |
| Gmail | Client inquiry intake and email communication |
| WhatsApp Cloud API | Internal notifications to the team |

### Architecture Flow

```text
Client
  |
  v
Gmail Inbox
  |
  v
n8n Workflow
  |
  v
Client Identification
  |
  v
Supabase Database
  |
  v
AI Inquiry Agent (Groq)
  |
  v
Requirement Extraction
  |
  +------> Email Response
  |
  +------> Update Client Records
  |
  +------> WhatsApp Notification
             |
             v
       StarVoniq Team
```

## Database Design

Supabase provides persistent storage for client information and communication history.

The database is organized into four primary tables:

### 
