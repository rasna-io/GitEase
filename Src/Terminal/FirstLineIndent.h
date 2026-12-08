#pragma once

#include <QObject>
#include <QPointer>
#include <QQmlEngine>
#include <QQuickTextDocument>

class QTextDocument;

/**
 * @brief Indents only the first line of a TextEdit, the way a console lays out what is typed
 *        after its prompt.
 *
 * The terminal's command line is a TextEdit as wide as the terminal, laid over the prompt's last
 * line. Indenting its first line by the prompt's width starts the command right after the prompt,
 * while the lines it wraps onto start back at the left edge, like cmd or any console.
 *
 * Usage, as a child of the TextEdit:
 * @code
 * FirstLineIndent { document: edit.textDocument; indent: promptEnd.x }
 * @endcode
 *
 * The indent is applied again whenever the text is replaced (a new text resets the formatting).
 */
class FirstLineIndent : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QQuickTextDocument *document READ document WRITE setDocument NOTIFY documentChanged FINAL)
    Q_PROPERTY(qreal indent READ indent WRITE setIndent NOTIFY indentChanged FINAL)

public:
    explicit FirstLineIndent(QObject *parent = nullptr);

    QQuickTextDocument *document() const;
    void setDocument(QQuickTextDocument *document);

    qreal indent() const;
    void setIndent(qreal indent);

signals:
    void documentChanged();
    void indentChanged();

private:
    /**
     * @brief Sets the first block's indent when it differs, so applying it is idempotent and a
     *        change it causes never leads to another.
     */
    void apply();

    QPointer<QQuickTextDocument> m_document;
    QPointer<QTextDocument>      m_textDocument;
    QMetaObject::Connection      m_contentsConnection;
    qreal                        m_indent = 0;
};
