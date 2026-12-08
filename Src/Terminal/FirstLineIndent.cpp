#include "FirstLineIndent.h"

#include <QTextBlock>
#include <QTextBlockFormat>
#include <QTextCursor>
#include <QTextDocument>

FirstLineIndent::FirstLineIndent(QObject *parent)
    : QObject(parent)
{
}

QQuickTextDocument *FirstLineIndent::document() const
{
    return m_document;
}

void FirstLineIndent::setDocument(QQuickTextDocument *document)
{
    if (m_document == document)
        return;

    QObject::disconnect(m_contentsConnection);

    m_document     = document;
    m_textDocument = document ? document->textDocument() : nullptr;

    // A new text comes with default formatting, the indent included
    if (m_textDocument)
        m_contentsConnection = connect(m_textDocument, &QTextDocument::contentsChanged,
                                       this, &FirstLineIndent::apply);

    apply();
    emit documentChanged();
}

qreal FirstLineIndent::indent() const
{
    return m_indent;
}

void FirstLineIndent::setIndent(qreal indent)
{
    if (qFuzzyCompare(m_indent, indent))
        return;

    m_indent = indent;
    apply();
    emit indentChanged();
}

void FirstLineIndent::apply()
{
    QTextDocument *document = m_textDocument;
    if (!document)
        return;

    const QTextBlock first = document->firstBlock();
    if (!first.isValid() || qFuzzyCompare(first.blockFormat().textIndent() + 1, m_indent + 1))
        return;

    // Not an edit of the user's: kept out of the undo history the way TextDirectionManager does,
    // folded into the last edit when there is one, and not recorded on a fresh text
    const bool freshText   = !document->isUndoAvailable();
    const bool undoEnabled = document->isUndoRedoEnabled();
    if (freshText)
        document->setUndoRedoEnabled(false);

    QTextCursor cursor(document);
    if (freshText)
        cursor.beginEditBlock();
    else
        cursor.joinPreviousEditBlock();

    QTextBlockFormat format;
    format.setTextIndent(m_indent);
    cursor.setPosition(first.position());
    cursor.mergeBlockFormat(format);

    cursor.endEditBlock();

    if (freshText)
        document->setUndoRedoEnabled(undoEnabled);
}
